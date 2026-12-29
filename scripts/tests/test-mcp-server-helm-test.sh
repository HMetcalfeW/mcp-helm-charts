#!/usr/bin/env bash
#
# test-mcp-server-helm-test.sh — Run the mcp-server helm test script against a mock server.
#
# The script is run as the hook pod runs it, with `node -e`. Each case reaches one of its
# exits, or one way a server may answer, and checks every request the server received.
# Needs node.
#
# Exit: 0 every case passed; 1 a case failed, or node is missing.

set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
if ! command -v node >/dev/null 2>&1; then
  echo "test-mcp-server-helm-test: node not found: install it with 'brew install node'" >&2
  exit 1
fi
check="$(cat "$root/charts/mcp-server/files/mcp-check.js")"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/mcp-check-test.XXXXXX")"
mock=""
late_mock=""

stop_mocks() {
  local pid
  for pid in $mock $late_mock; do
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  done
}
trap 'stop_mocks; rm -rf "$tmp"' EXIT

node "$root/scripts/tests/mock-mcp-server.js" >"$tmp/port" 2>>"$tmp/requests" &
mock=$!
for _ in $(seq 100); do
  [[ -s "$tmp/port" ]] && break
  sleep 0.1
done
port="$(cat "$tmp/port")"
if [[ -z "$port" ]]; then
  echo "test-mcp-server-helm-test: the mock server did not start" >&2
  exit 1
fi

failures=0
total=0
clock="" # code run before the script
nl=$'\n'

# expect STATUS OUTPUT MCP_EXPECT PATH [REQUEST...]: OUTPUT is part of the one line printed,
# or all of it when a newline is on each side, and PATH "-" leaves MCP_URL unset. The REQUESTs
# are all the server received, in order:
#   I  initialize       N  notifications/initialized  L  tools/list
#   D  server/discover
#   X=VERSION  DELETE of the path's session, with that protocol version header
#   A  the mock answered a DELETE that the script should have given up on
#   T  a fetch that times_out failed, before it reached the server
#   R  a fetch that times_out refused, likewise
expect() {
  local status="$1" want="$2" mcp_expect="$3" path="$4" got=0 output log want_log="" request line
  shift 4
  for request in "$@"; do
    case "$request" in
      D) line="server/discover" ;;
      I) line="initialize" ;;
      N) line="notifications/initialized" ;;
      L) line="tools/list" ;;
      A) line="DELETE answered" ;;
      T) line="connect timed out" ;;
      R) line="connect refused" ;;
      X=*) line="DELETE /$path s-$path ${request#X=}" ;;
      *) line="unknown request $request" ;;
    esac
    want_log+="${want_log:+$nl}$line"
  done
  local -a vars=("MCP_EXPECT=$mcp_expect")
  [[ "$path" == "-" ]] || vars+=("MCP_URL=http://127.0.0.1:$port/$path")
  : >"$tmp/requests"
  output="$(env -u MCP_URL "${vars[@]}" node -e "$clock$check" 2>&1)" || got=$?
  log="$(cat "$tmp/requests")"
  total=$((total + 1))
  # BEYOND-THE-CUT is what the mock puts where the line must not reach: past the 200
  # characters an error is cut to, and in a body that comes too late.
  if [[ $got -ne $status || "$nl$output$nl" != *"$want"* || "$output" == *"$nl"* ||
    "$output" == *BEYOND-THE-CUT* || "$log" != "$want_log" ]]; then
    echo "FAIL: $mcp_expect /$path: want exit $status with '$want' and requests '$want_log'," \
      "got exit $got: $output '$log'" >&2
    failures=$((failures + 1))
  fi
}

# A refused initialize is retried, which takes real seconds, so those runs go on
# beside the cases below and are judged at the end. The guard ends a check that
# never gives up.
guard="setTimeout(() => { console.error('gave up after 30 s'); process.exit(3); }, 30000).unref();"

free_port() {
  node -e 'const s = require("node:net").createServer();
    s.listen(0, "127.0.0.1", () => { console.log(s.address().port); s.close(); });'
}

# beside NAME MCP_EXPECT PORT PATH: one run of the script, its output, status and seconds kept in files.
beside() {
  local got=0 start=$SECONDS
  env "MCP_EXPECT=$2" "MCP_URL=http://127.0.0.1:$3/$4" node -e "$guard$check" >"$tmp/$1" 2>&1 || got=$?
  echo "$got" >"$tmp/$1.status"
  echo "$((SECONDS - start))" >"$tmp/$1.seconds"
}

# judge NAME STATUS OUTPUT, as in expect.
judge() {
  local got output
  got="$(cat "$tmp/$1.status")"
  output="$(cat "$tmp/$1")"
  total=$((total + 1))
  if [[ $got -ne $2 || "$output" != *"$3"* || "$output" == *"$nl"* ]]; then
    echo "FAIL: $1: want exit $2 with '$3', got exit $got: $output" >&2
    failures=$((failures + 1))
  fi
}

late_port="$(free_port)"
dead_port="$(free_port)" # nothing ever listens here
beside late-tools tools "$late_port" json &
runs=("$!")
beside late-unauthorized unauthorized "$late_port" unauthorized &
runs+=("$!")
beside dead tools "$dead_port" json &
runs+=("$!")
# Started after those runs, so that it listens about 2 s after their first try.
node "$root/scripts/tests/mock-mcp-server.js" "$late_port" 2000 >/dev/null 2>"$tmp/late-requests" &
late_mock=$!

v=2025-03-26 # the version the mock's initialize agrees to
legacy_ok="listed 1 tool(s), first: echo, MCP $v"
modern_ok="listed 1 tool(s), first: echo, MCP 2026-07-28"
unsupported='HTTP 400 {"code":-32022,"message":"Unsupported protocol version","data":{"supported":["2099-01-01"]}}'
refused='initialize: HTTP 400 {"code":-32000,"message":"Bad Request"}; server/discover: HTTP'
hint="initialize: HTTP 401: the server wants a token; if that is intended, set helmTest.expect to unauthorized"
# The two pass lines whole, but for the newline that ends each.
tools_line="${nl}OK: http://127.0.0.1:$port/json $legacy_ok"
unauthorized_line="${nl}OK: http://127.0.0.1:$port/unauthorized answered 401 to a request without a token"

#      status  output                                     MCP_EXPECT    path           requests
# Servers with initialize: the requests of chart 0.6.0, and no server/discover.
expect 0       "$tools_line$nl"                           tools         json           I N L # no session
expect 0       "$legacy_ok"                               tools         sse            I N L "X=$v" # stream left open
expect 0       "$legacy_ok"                               tools         drop           I N L "X=$v" # DELETE unanswered
expect 0       "$legacy_ok"                               tools         both           I N L "X=$v" # 2026-07-28 too
expect 0       "$legacy_ok"                               tools         fragile        I N L "X=$v" # breaks on an unknown method

# Servers of MCP 2026-07-28 only.
expect 0       "$modern_ok"                               tools         modern         I D L
expect 0       "$modern_ok"                               tools         modernsse      I D L # streams left open
expect 0       "$modern_ok"                               tools         modern200      I D L # initialize refused with 200
expect 0       "$modern_ok"                               tools         modernsession  I D L X=undefined # closed, not sent
expect 1       "tools/list returned no tools"             tools         modernempty    I D L
expect 1       'tools/list: HTTP 404 {"code":-32601'      tools         modernnotools  I D L
expect 1       "without an answer to request 2"           tools         moderncut      I D L

# initialize refused, and server/discover does not show 2026-07-28.
expect 1       "$refused 400"                             tools         noinit         I D # would list tools
expect 1       "$refused 200"                             tools         anything       I D
expect 1       "$refused 200"                             tools         otherversion   I D
expect 1       "initialize: $unsupported; server/discover: $unsupported" \
                                                          tools         neither        I D
expect 1       "$refused 200"                             tools         stringversions I D # not a list
expect 1       "$refused 500"                             tools         discovererror  I D # names 2026-07-28

# The 2026-07-28 side of these is healthy: only a refused initialize reaches it.
expect 0       "$modern_ok"                               tools         init400        I D L
expect 0       "$modern_ok"                               tools         init404        I D L
expect 0       "$modern_ok"                               tools         init405        I D L
expect 0       "$modern_ok"                               tools         initunsupported I D L
expect 1       "initialize: HTTP 429"                     tools         init429        I
expect 1       "initialize: HTTP 500"                     tools         init500        I
expect 1       "initialize: HTTP 503"                     tools         init503        I
expect 1       "initialize: HTTP 500"                     tools         init500result  I # has a result
expect 1       "initialize: HTTP 200"                     tools         initempty      I # no result, no error
expect 1       "initialize: HTTP 200"                     tools         initnull       I
expect 1       'initialize: HTTP 200 {"code":-32603,"message":"boom"}' \
                                                          tools         initinternal   I
expect 1       'initialize: HTTP 400 {"code":-32603'      tools         init400internal I
expect 1       "initialize: HTTP 500"                     tools         error500       I
expect 1       "initialize: HTTP 200"                     tools         html           I

# Tokens: initialize alone decides.
expect 0       "$unauthorized_line$nl"                    unauthorized  unauthorized   I
expect 1       "$hint"                                    tools         unauthorized   I
expect 1       "got 200"                                  unauthorized  json           I
expect 1       "got 200"                                  unauthorized  empty          I X=undefined # session closed
expect 1       "got 400"                                  unauthorized  error400       I
expect 1       "got 500"                                  unauthorized  error500       I
expect 1       "got 400"                                  unauthorized  modern         I

# Server text stays on the one line.
expect 0       'first: echo\nOK: forged, MCP'             tools         newlinename    I N L "X=$v"
expect 0       "MCP $v\n"                                 tools         trailingver    I N L "X=$v"
# No header can hold this version, so nothing after initialize is sent.
expect 1       "$v\nOK: forged"                           tools         newlinever     I

# Failures
expect 1       "without an answer to request 1"           tools         cut            I X=undefined # none agreed
expect 1       "initialize: other side closed"            tools         hangup         I # no answer, no fallback
expect 1       "notifications/initialized: HTTP 500"      tools         noready        I N "X=$v"
expect 1       "tools/list: HTTP 500"                     tools         nolist         I N L "X=$v"
expect 1       'tools/list: HTTP 500 {"code":-32603,"message":"xxx' \
                                                          tools         longerror      I N L "X=$v"
expect 1       "tools/list: HTTP 500"                     tools         slowerror      I N L "X=$v" # 5 s for the body
expect 1       'tools/list: HTTP 500 "in time"'           tools         lateerror      I N L "X=$v"
expect 1       "tools/list: HTTP 500"                     tools         cuterror       I N L "X=$v" # body cut off
expect 1       "tools/list: HTTP 200"                     tools         garbled        I N L "X=$v"
expect 1       "tools/list returned no tools"             tools         empty          I N L "X=$v"
expect 1       "MCP_EXPECT must be tools or unauthorized" bogus         json
expect 1       "MCP_URL is not set"                       tools         -
# The limits of 60 s a request and 5 s a DELETE, on a clock 20 times as fast.
clock='const real = AbortSignal.timeout; AbortSignal.timeout = (ms) => real(ms / 20);'
expect 1       "initialize: The operation was aborted due to timeout" \
                                                          tools         late           I
expect 0       "$legacy_ok"                               tools         slowdelete     I N L "X=$v"

# fails CALL CAUSE: the script's fetch number CALL fails as a connection does, with CAUSE.
fails() {
  clock="const real = fetch; let call = 0; globalThis.fetch = (...args) =>
    ++call === $1 ? Promise.reject(new TypeError('fetch failed', { cause: $2 })) : real(...args);"
}
error() {
  echo "Object.assign(new Error('$1 by the test'), { code: '$1' })"
}
several() {
  echo "Object.assign(new AggregateError([$(error ENETUNREACH), $(error "$1")]), { code: 'ENETUNREACH' })"
}
# times_out WHEN [R] [CAUSE]: the script's fetches whose number, `call`, meets the condition WHEN
# fail as a connection that times out does in Node, 10 s after they start: the seconds are added
# to Date.now, not waited. CAUSE, if given, is what they fail with. Fetch number R, if not 0, is
# refused at once instead.
times_out() {
  local cause="${3:-$(error UND_ERR_CONNECT_TIMEOUT)}"
  clock="$guard const real = fetch, now = Date.now; let skipped = 0, call = 0;
    Date.now = () => now() + skipped;
    globalThis.fetch = (...args) => {
      const refused = ++call === ${2:-0};
      if (!refused && !($1)) return real(...args);
      if (!refused) skipped += 10000;
      const line = refused ? 'connect refused\n' : 'connect timed out\n';
      require('node:fs').appendFileSync('$tmp/requests', line);
      const cause = refused ? $(error ECONNREFUSED) : $cause;
      return Promise.reject(new TypeError('fetch failed', { cause }));
    };"
}
# One address refused, and the connection to another timed out.
refused_and_timed_out="Object.assign(new AggregateError([$(error ECONNREFUSED),
  $(error UND_ERR_CONNECT_TIMEOUT)]), { code: 'ECONNREFUSED' })"
modern_line="${nl}OK: http://127.0.0.1:$port/modern $modern_ok"
# A first connection that times out is tried again, until about 25 s after the first try:
# three tries, then final.
times_out 'call == 1'
expect 0       "$tools_line, connected on attempt 2$nl"   tools         json           T I N L
times_out 'call == 1'
expect 0       "$unauthorized_line, connected on attempt 2$nl" \
                                                          unauthorized  unauthorized   T I
times_out 'call == 1' # a server without initialize
expect 0       "$modern_line, connected on attempt 2$nl"  tools         modern         T I D L
times_out 'call <= 2' 1 # refused, then timed out: the longer window applies
expect 0       "$tools_line, connected on attempt 3$nl"   tools         json           R T I N L
times_out 'call == 1' 0 "$refused_and_timed_out" # likewise, in one failure
expect 0       "$tools_line, connected on attempt 2$nl"   tools         json           T I N L
times_out 'call == 1' 2 # timed out, then refused: the 10 s count from the first try
expect 1       "initialize: ECONNREFUSED by the test"     tools         json           T R
times_out true
expect 1       "initialize: UND_ERR_CONNECT_TIMEOUT by the test" \
                                                          tools         json           T T T

# So is a later request whose connection times out, with the same limit from its own first try.
times_out 'call == 2'
expect 0       "$tools_line, notifications/initialized connected on attempt 2$nl" \
                                                          tools         json           I T N L
times_out 'call == 3'
expect 0       "$tools_line, tools/list connected on attempt 2$nl" \
                                                          tools         json           I N T L
times_out 'call == 2'
expect 0       "$modern_line, server/discover connected on attempt 2$nl" \
                                                          tools         modern         I T D L
times_out 'call == 3'
expect 0       "$modern_line, tools/list connected on attempt 2$nl" \
                                                          tools         modern         I D T L
times_out '[1, 3, 5].includes(call)' # every request of one run
want="$tools_line, connected on attempt 2, notifications/initialized connected on attempt 2"
expect 0       "$want, tools/list connected on attempt 2$nl" \
                                                          tools         json           T I T N T L
times_out '[1, 2, 4, 5].includes(call)' # 40 s in all, 20 s for each request
want="$tools_line, connected on attempt 3, notifications/initialized connected on attempt 3$nl"
expect 0       "$want"                                    tools         json           T T I T T N L
times_out 'call == 2' 0 "$refused_and_timed_out"
expect 0       "$tools_line, notifications/initialized connected on attempt 2$nl" \
                                                          tools         json           I T N L
times_out 'call >= 2'
expect 1       "notifications/initialized: UND_ERR_CONNECT_TIMEOUT by the test" \
                                                          tools         json           I T T T
times_out 'call >= 3'
expect 1       "tools/list: UND_ERR_CONNECT_TIMEOUT by the test" \
                                                          tools         json           I N T T T
times_out 'call >= 2'
expect 1       "server/discover: UND_ERR_CONNECT_TIMEOUT by the test" \
                                                          tools         modern         I T T T
times_out 'call == 2' 3 # timed out, then refused: a later request is not retried when refused
expect 1       "notifications/initialized: ECONNREFUSED by the test" \
                                                          tools         json           I T R
times_out 'call == 4' # the DELETE that closes the session is not retried
expect 0       "$legacy_ok$nl"                            tools         sse            I N L T

# A refused connection is retried for initialize only, and no other error is retried, so each of
# these failures, a single one, is final.
fails 1 "$(error ENOTFOUND)"
expect 1       "initialize: ENOTFOUND by the test"        tools         json
fails 1 "$(error ECONNRESET)"
expect 1       "initialize: ECONNRESET by the test"       tools         json
fails 1 "$(several ETIMEDOUT)"
expect 1       "initialize: ENETUNREACH"                  tools         json
fails 1 "$(error UND_ERR_HEADERS_TIMEOUT)" # connected: another timeout
expect 1       "initialize: UND_ERR_HEADERS_TIMEOUT by the test" \
                                                          tools         json
fails 2 "$(error ECONNRESET)"
expect 1       "notifications/initialized: ECONNRESET by the test" \
                                                          tools         json           I
fails 1 "$(several ECONNREFUSED)" # one address of two refused
expect 0       "$legacy_ok"                               tools         json           I N L
fails 2 "$(error ECONNREFUSED)"
expect 1       "notifications/initialized: ECONNREFUSED by the test" \
                                                          tools         json           I
fails 3 "$(error ECONNREFUSED)"
expect 1       "tools/list: ECONNREFUSED by the test"     tools         json           I N
fails 2 "$(error ECONNREFUSED)"
expect 1       "server/discover: ECONNREFUSED by the test" \
                                                          tools         modern         I
clock=""

# A server that listens late, and one that never does.
wait "${runs[@]}"
judge late-tools 0 "$legacy_ok, connected on attempt "
judge late-unauthorized 0 "answered 401 to a request without a token, connected on attempt "
judge dead 1 "initialize: connect ECONNREFUSED"
total=$((total + 1))
took="$(cat "$tmp/dead.seconds")" # 10 s of tries, and room for a slow machine
if ((took < 9 || took > 18)); then
  echo "FAIL: dead: want about 10 s of tries, got ${took} s" >&2
  failures=$((failures + 1))
fi
total=$((total + 1))
want="initialize${nl}initialize${nl}notifications/initialized${nl}tools/list"
got="$(LC_ALL=C sort "$tmp/late-requests")"
if [[ "$got" != "$want" ]]; then
  echo "FAIL: the late server: want requests '$want', got '$got'" >&2
  failures=$((failures + 1))
fi

echo "test-mcp-server-helm-test: $((total - failures)) of $total cases passed"
[[ $failures -eq 0 ]]
