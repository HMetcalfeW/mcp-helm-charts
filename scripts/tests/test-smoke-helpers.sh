#!/usr/bin/env bash
#
# test-smoke-helpers.sh — Regression tests for the smoke test tooling.
#
# Runs scripts/smoke-test-atlassian.sh and scripts/test-helpers.sh against stub
# kubectl, kind, helm and curl (scripts/tests/stubs). No network, no cluster, no
# .env file. Guards against these past failures:
#   - log lines and `kubectl wait` output leaking into POD_NAME
#   - the port-forward holding $(...) open forever (the run hung)
#   - the port-forward surviving the EXIT trap
#   - curl's `|| echo 000` turning a streaming 200 into "200000"
#   - `grep -q` on `kind get clusters` matching a longer cluster name
#
# Usage:
#   ./scripts/tests/test-smoke-helpers.sh
#
# Optional, to run the same tests against another copy of the scripts:
#   SMOKE_SCRIPT=/path/smoke-test-atlassian.sh HELPERS_PATH=/path/test-helpers.sh
#

set -euo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SMOKE_SCRIPT="${SMOKE_SCRIPT:-${TESTS_DIR}/../smoke-test-atlassian.sh}"
HELPERS_PATH="${HELPERS_PATH:-${TESTS_DIR}/../test-helpers.sh}"
STUB_DIR="${TESTS_DIR}/stubs"
WATCHDOG_SECONDS=20

SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/mcp-smoke-tests.XXXXXX")"
FAILURES=0
CASE_NUM=0

# Orphans only exist when the code under test leaks a port-forward; kill them so
# a failing run does not leave sleeping processes behind.
cleanup_scratch() {
  local pidfile pid
  for pidfile in "$SCRATCH"/*/port-forward.log; do
    [[ -f "$pidfile" ]] || continue
    while read -r pid _; do
      kill "$pid" 2>/dev/null || true
    done <"$pidfile"
  done
  rm -r "$SCRATCH"
}
trap cleanup_scratch EXIT

# ── Assertions ─────────────────────────────────────────────────────────────────
pass() { echo "  ok   $*"; }
bad()  { echo "  FAIL $*"; FAILURES=$((FAILURES + 1)); }

assert_eq() {
  local want="$1" got="$2" what="$3"
  if [[ "$got" == "$want" ]]; then pass "$what"; else bad "$what (want '${want}', got '${got}')"; fi
}

assert_contains() {
  local haystack="$1" needle="$2" what="$3"
  if [[ "$haystack" == *"$needle"* ]]; then pass "$what"; else bad "$what (missing '${needle}')"; fi
}

assert_not_contains() {
  local haystack="$1" needle="$2" what="$3"
  if [[ "$haystack" != *"$needle"* ]]; then pass "$what"; else bad "$what (found '${needle}')"; fi
}

# ── Harness ────────────────────────────────────────────────────────────────────
# Runs "$@" in the background with a polling watchdog (macOS has no GNU timeout).
# Sets RC to its exit status, or 124 if it had to be killed.
RC=0
run_with_watchdog() {
  local limit="$1"
  shift
  local pid waited=0
  "$@" &
  pid=$!
  # 10 polls per second
  while kill -0 "$pid" 2>/dev/null; do
    if ((waited >= limit * 10)); then
      kill "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
      RC=124
      return 0
    fi
    sleep 0.1
    waited=$((waited + 1))
  done
  RC=0
  wait "$pid" || RC=$?
}

new_case() {
  CASE_NUM=$((CASE_NUM + 1))
  CASE_DIR="${SCRATCH}/case${CASE_NUM}"
  mkdir -p "$CASE_DIR"
  echo "==> $1"
}

# Echoes whether the first PID recorded by the stub port-forward is still alive.
port_forward_state() {
  local log="${CASE_DIR}/port-forward.log" pid
  if [[ ! -s "$log" ]]; then echo "never-started"; return 0; fi
  read -r pid _ <"$log"
  if kill -0 "$pid" 2>/dev/null; then echo "alive"; else echo "gone"; fi
}

# Runs the whole smoke script against the stubs. Sets RC and OUTPUT.
# Extra arguments are VAR=value settings for the stubs.
OUTPUT=""
run_smoke() {
  run_with_watchdog "$WATCHDOG_SECONDS" env \
    PATH="${STUB_DIR}:${PATH}" \
    STUB_LOG_DIR="$CASE_DIR" \
    MCP_ENV_FILE="${SCRATCH}/no-such-env-file" \
    JIRA_URL="https://jira.example.invalid" \
    JIRA_USERNAME="stub-user" \
    JIRA_API_TOKEN="stub-token" \
    PF_READY_ATTEMPTS=3 \
    PF_READY_INTERVAL=0.2 \
    "$@" \
    bash "$SMOKE_SCRIPT" >"${CASE_DIR}/output.txt" 2>&1
  OUTPUT="$(cat "${CASE_DIR}/output.txt")"
}

# Runs a snippet in its own bash with the helpers sourced and the stubs on PATH.
# A separate bash -c, not a $(...) subshell, so errexit really applies to it: on
# bash 5 errexit is ignored inside a substitution that sits in an && list.
# Sets RC and OUTPUT (stdout only; stderr goes to the case's stderr.txt).
run_helper_snippet() {
  local snippet="$1"
  shift
  local rc=0
  OUTPUT="$(
    # shellcheck disable=SC2016 # $1/$2 expand in the child bash, not here
    env PATH="${STUB_DIR}:${PATH}" STUB_LOG_DIR="$CASE_DIR" "$@" \
      bash -c 'set -euo pipefail; source "$1"; eval "$2"' _ "$HELPERS_PATH" "$snippet" \
      2>"${CASE_DIR}/stderr.txt"
  )" || rc=$?
  RC=$rc
}

# ── Cases ──────────────────────────────────────────────────────────────────────
new_case "wait_for_ready_pod prints only the pod name on stdout"
run_helper_snippet 'wait_for_ready_pod "app=x" ns 5'
assert_eq 0 "$RC" "wait_for_ready_pod exits 0"
assert_eq "stub-pod-abc" "$OUTPUT" "captured pod name is exactly the stub name"

new_case "errexit applies inside helper snippets (harness self-check)"
run_helper_snippet 'false; echo after'
assert_eq 1 "$RC" "a failing command stops the snippet"
assert_eq "" "$OUTPUT" "nothing ran after the failure"

new_case "wait_for_ready_pod fails when kubectl wait times out"
run_helper_snippet 'wait_for_ready_pod "app=x" ns 5' STUB_KUBECTL_WAIT_FAIL=1
if [[ "$RC" -ne 0 ]]; then pass "wait_for_ready_pod exits nonzero (${RC})"; else bad "wait_for_ready_pod exited 0 after a failed wait"; fi
assert_eq "" "$OUTPUT" "no pod name is printed on failure"

new_case "ensure_kind_cluster reuses an exactly matching cluster"
run_helper_snippet 'ensure_kind_cluster' STUB_KIND_CLUSTERS=mcp-helm-test
assert_eq 0 "$RC" "ensure_kind_cluster exits 0"
assert_not_contains "$(cat "${CASE_DIR}/kind.log")" "create cluster" "no cluster was created"

new_case "ensure_kind_cluster does not match a longer cluster name"
run_helper_snippet 'ensure_kind_cluster' STUB_KIND_CLUSTERS=mcp-helm-test-2
assert_eq 0 "$RC" "ensure_kind_cluster exits 0"
assert_contains "$(cat "${CASE_DIR}/kind.log")" "create cluster --name mcp-helm-test" "cluster was created"

new_case "smoke test passes, returns promptly and cleans up the port-forward"
SECONDS=0
run_smoke STUB_CURL_MODE=ok
elapsed=$SECONDS
assert_eq 0 "$RC" "smoke script exits 0 (124 means it hung)"
assert_contains "$OUTPUT" "Smoke test PASSED" "reports PASSED"
assert_contains "$OUTPUT" "Pod:       stub-pod-abc" "POD_NAME is exactly the stub pod name"
assert_contains "$OUTPUT" "Endpoint:  HTTP 200" "endpoint status is exactly 200"
assert_contains "$(cat "${CASE_DIR}/port-forward.log")" "pod/stub-pod-abc 18080:8080" "port-forward targeted the clean pod name"
if ((elapsed < 15)); then pass "finished in ${elapsed}s"; else bad "took ${elapsed}s"; fi
assert_eq "gone" "$(port_forward_state)" "port-forward process is gone after the script exits"

new_case "streaming endpoint (curl times out after printing 200) reports 200, not 200000"
run_smoke STUB_CURL_MODE=stream
assert_eq 0 "$RC" "smoke script exits 0"
assert_contains "$OUTPUT" "Endpoint:  HTTP 200" "endpoint status is exactly 200"
assert_not_contains "$OUTPUT" "200000" "status was not double-printed"
assert_eq "gone" "$(port_forward_state)" "port-forward process is gone after the script exits"

new_case "failing curl fails the smoke test and still cleans up"
run_smoke STUB_CURL_MODE=fail
if [[ "$RC" -ne 0 && "$RC" -ne 124 ]]; then pass "smoke script exits nonzero (${RC})"; else bad "smoke script exit was ${RC}, want a plain failure"; fi
assert_not_contains "$OUTPUT" "Smoke test PASSED" "does not report PASSED"
assert_contains "$OUTPUT" "Could not connect to server" "reports the connection failure"
assert_eq "gone" "$(port_forward_state)" "port-forward process is gone after the failure"
assert_contains "$(cat "${CASE_DIR}/helm.log")" "uninstall smoke-atlassian" "release cleanup still ran"

new_case "HTTP 500 fails the smoke test with an actionable message and still cleans up"
run_smoke STUB_CURL_MODE=http500
if [[ "$RC" -ne 0 && "$RC" -ne 124 ]]; then pass "smoke script exits nonzero (${RC})"; else bad "smoke script exit was ${RC}, want a plain failure"; fi
assert_not_contains "$OUTPUT" "Smoke test PASSED" "does not report PASSED"
assert_contains "$OUTPUT" "Server is up but failing (HTTP 500" "names the 5xx status"
assert_eq "gone" "$(port_forward_state)" "port-forward process is gone after the failure"
assert_contains "$(cat "${CASE_DIR}/helm.log")" "uninstall smoke-atlassian" "release cleanup still ran"

new_case "HTTP 404 is a partial pass"
run_smoke STUB_CURL_MODE=http404
assert_eq 0 "$RC" "smoke script exits 0"
assert_contains "$OUTPUT" "treating as partial pass" "warns about the partial pass"
assert_contains "$OUTPUT" "Endpoint:  HTTP 404" "reports the 404 status"
assert_eq "gone" "$(port_forward_state)" "port-forward process is gone after the script exits"

# ── Result ─────────────────────────────────────────────────────────────────────
echo ""
if ((FAILURES > 0)); then
  echo "${FAILURES} assertion(s) failed"
  exit 1
fi
echo "All smoke helper tests passed"
