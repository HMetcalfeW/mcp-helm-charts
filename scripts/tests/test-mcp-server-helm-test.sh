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

stop_mock() {
  if [[ -n "$mock" ]]; then
    kill "$mock" 2>/dev/null || true
    wait "$mock" 2>/dev/null || true
    mock=""
  fi
}
trap 'stop_mock; rm -rf "$tmp"' EXIT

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
# and PATH "-" leaves MCP_URL unset. The REQUESTs are all the server received, in order:
#   I  initialize       N  notifications/initialized  L  tools/list
#   D  server/discover
#   X=VERSION  DELETE of the path's session, with that protocol version header
#   A  the mock answered a DELETE that the script should have given up on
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
  if [[ $got -ne $status || "$output" != *"$want"* || "$output" == *"$nl"* ||
    "$output" == *BEYOND-THE-CUT* || "$log" != "$want_log" ]]; then
    echo "FAIL: $mcp_expect /$path: want exit $status with '$want' and requests '$want_log'," \
      "got exit $got: $output '$log'" >&2
    failures=$((failures + 1))
  fi
}

v=2025-03-26 # the version the mock's initialize agrees to
legacy_ok="listed 1 tool(s), first: echo, MCP $v"
modern_ok="listed 1 tool(s), first: echo, MCP 2026-07-28"
unsupported='HTTP 400 {"code":-32022,"message":"Unsupported protocol version","data":{"supported":["2099-01-01"]}}'
refused='initialize: HTTP 400 {"code":-32000,"message":"Bad Request"}; server/discover: HTTP'
hint="initialize: HTTP 401: the server wants a token; if that is intended, set helmTest.expect to unauthorized"

#      status  output                                     MCP_EXPECT    path           requests
# Servers with initialize: the requests of chart 0.6.0, and no server/discover.
expect 0       "$legacy_ok"                               tools         json           I N L # no session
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
expect 0       "answered 401"                             unauthorized  unauthorized   I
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
clock=""
stop_mock # nothing listens on the port now
expect 1       "initialize: connect ECONNREFUSED"         tools         json

echo "test-mcp-server-helm-test: $((total - failures)) of $total cases passed"
[[ $failures -eq 0 ]]
