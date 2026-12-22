#!/usr/bin/env bash
#
# test-mcp-server-helm-test.sh — Run the mcp-server helm test script against a mock server.
#
# The script is run as the hook pod runs it, with `node -e`. Each case reaches one of its
# exits, or one way a server may answer, and checks the DELETE that closes its session.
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

node "$root/scripts/tests/mock-mcp-server.js" >"$tmp/port" 2>>"$tmp/deletes" &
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

# expect STATUS OUTPUT MCP_EXPECT PATH [VERSION]: PATH "-" leaves MCP_URL unset. VERSION
# is given when a DELETE for the session must arrive, with that protocol version header.
expect() {
  local status="$1" want="$2" mcp_expect="$3" path="$4" version="${5:-}" got=0 output deleted want_deleted=""
  local -a vars=("MCP_EXPECT=$mcp_expect")
  [[ "$path" == "-" ]] || vars+=("MCP_URL=http://127.0.0.1:$port/$path")
  [[ -z "$version" ]] || want_deleted="DELETE /$path s-$path $version"
  : >"$tmp/deletes"
  output="$(env -u MCP_URL "${vars[@]}" node -e "$check" 2>&1)" || got=$?
  deleted="$(cat "$tmp/deletes")"
  total=$((total + 1))
  if [[ $got -ne $status || "$output" != *"$want"* || "$deleted" != "$want_deleted" ]]; then
    echo "FAIL: $mcp_expect /$path: want exit $status with '$want' and '$want_deleted', got exit $got: $output '$deleted'" >&2
    failures=$((failures + 1))
  fi
}

#      status  output                                      MCP_EXPECT    path          DELETE's version
expect 0       "listed 1 tool(s), first: echo"             tools         json # no session
expect 0       "listed 1 tool(s), first: echo"             tools         sse           2025-03-26 # stream left open
expect 0       "listed 1 tool(s), first: echo"             tools         drop          2025-03-26 # DELETE unanswered
expect 0       "answered 401"                              unauthorized  unauthorized
expect 1       "expected 401"                              unauthorized  json
expect 1       "expected 401"                              unauthorized  empty         undefined # session closed
expect 1       "initialize: HTTP 500"                      tools         error500
expect 1       'initialize: {"code":-32603'                tools         rpcerror
expect 1       "the stream ended without an answer"        tools         cut           undefined # none agreed
expect 1       "notifications/initialized: HTTP 500"       tools         noready       2025-03-26
expect 1       "tools/list: HTTP 500"                      tools         nolist        2025-03-26
expect 1       "tools/list returned no tools"              tools         empty         2025-03-26
expect 1       "MCP_EXPECT must be tools or unauthorized"  bogus         json
expect 1       "MCP_URL is not set"                        tools         -
stop_mock # nothing listens on the port now
expect 1       "ECONNREFUSED"                              tools         json

echo "test-mcp-server-helm-test: $((total - failures)) of $total cases passed"
[[ $failures -eq 0 ]]
