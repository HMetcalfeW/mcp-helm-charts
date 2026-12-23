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
nl=$'\n'

# expect STATUS OUTPUT MCP_EXPECT PATH [REQUEST...]: OUTPUT is part of the one line printed,
# and PATH "-" leaves MCP_URL unset. The REQUESTs are all the server received, in order:
#   D  server/discover            I  initialize
#   N  notifications/initialized  L  tools/list
#   X=VERSION  DELETE of the path's session, with that protocol version header
#   P          DELETE of the session that came with the refusal of server/discover
expect() {
  local status="$1" want="$2" mcp_expect="$3" path="$4" got=0 output log want_log="" request line
  shift 4
  for request in "$@"; do
    case "$request" in
      D) line="server/discover" ;;
      I) line="initialize" ;;
      N) line="notifications/initialized" ;;
      L) line="tools/list" ;;
      X=*) line="DELETE /$path s-$path ${request#X=}" ;;
      P) line="DELETE /$path s-probe undefined" ;;
      *) line="unknown request $request" ;;
    esac
    want_log+="${want_log:+$nl}$line"
  done
  local -a vars=("MCP_EXPECT=$mcp_expect")
  [[ "$path" == "-" ]] || vars+=("MCP_URL=http://127.0.0.1:$port/$path")
  : >"$tmp/requests"
  output="$(env -u MCP_URL "${vars[@]}" node -e "$check" 2>&1)" || got=$?
  log="$(cat "$tmp/requests")"
  total=$((total + 1))
  # BEYOND-THE-CUT is what the mock puts past the 200 characters an error is cut to.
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

#      status  output                                     MCP_EXPECT    path           requests
# MCP 2026-07-28
expect 0       "$modern_ok"                               tools         modern         D L
expect 0       "$modern_ok"                               tools         modernsse      D L # streams left open
expect 0       "$modern_ok"                               tools         both           D L
expect 1       "tools/list returned no tools"             tools         modernempty    D L
expect 1       'tools/list: HTTP 404 {"code":-32601'      tools         modernnotools  D L
expect 1       "without an answer to request 2"           tools         moderncut      D L
expect 1       "got 200"                                  unauthorized  modern         D

# Older servers, reached through initialize.
expect 0       "$legacy_ok"                               tools         json           D I N L # no session
expect 0       "$legacy_ok"                               tools         sse            D I N L "X=$v" # stream left open
expect 0       "$legacy_ok"                               tools         drop           D I N L "X=$v" # DELETE unanswered
expect 0       "$legacy_ok"                               tools         refuse400      D I N L "X=$v"
expect 0       "$legacy_ok"                               tools         refuse200      D I N L "X=$v"
expect 0       "$legacy_ok"                               tools         refusesession  D P I N L "X=$v"
expect 0       "$legacy_ok"                               tools         anything       D I N L "X=$v"
expect 0       "$legacy_ok"                               tools         html           D I N L "X=$v" # probe answered, not JSON

# Tokens
expect 0       "answered 401"                             unauthorized  unauthorized   D
expect 0       "answered 401"                             unauthorized  latecheck      D I
expect 1       "server/discover: HTTP 401: the server wants a token; if that is intended, set helmTest.expect" \
                                                          tools         unauthorized   D
expect 1       "expected 401"                             unauthorized  json           D I
expect 1       "expected 401"                             unauthorized  empty          D I X=undefined # session closed

# Failures
expect 1       "initialize: $unsupported; server/discover: $unsupported" \
                                                          tools         neither        D I
expect 1       "initialize: HTTP 500; server/discover: HTTP 500" \
                                                          tools         error500       D I
expect 1       'initialize: HTTP 200 {"code":-32603,"message":"boom"}; server/discover: HTTP 400' \
                                                          tools         rpcerror       D I
expect 1       "without an answer to request 1"           tools         cut            D I X=undefined # none agreed
expect 1       "notifications/initialized: HTTP 500"      tools         noready        D I N "X=$v"
expect 1       "tools/list: HTTP 500"                     tools         nolist         D I N L "X=$v"
expect 1       'tools/list: HTTP 500 {"code":-32603,"message":"xxx' \
                                                          tools         longerror      D I N L "X=$v"
expect 1       "tools/list: HTTP 200"                     tools         garbled        D I N L "X=$v"
expect 1       "tools/list returned no tools"             tools         empty          D I N L "X=$v"
expect 1       "server/discover: other side closed"       tools         hangup         D # no fallback
expect 1       "MCP_EXPECT must be tools or unauthorized" bogus         json
expect 1       "MCP_URL is not set"                       tools         -
stop_mock # nothing listens on the port now
expect 1       "server/discover: connect ECONNREFUSED"    tools         json

echo "test-mcp-server-helm-test: $((total - failures)) of $total cases passed"
[[ $failures -eq 0 ]]
