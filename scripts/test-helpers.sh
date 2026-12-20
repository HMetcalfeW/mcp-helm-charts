#!/usr/bin/env bash
#
# test-helpers.sh — Shared functions for MCP Helm Charts test scripts.
#
# Source this file from chart-specific scripts:
#   SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
#   source "${SCRIPT_DIR}/test-helpers.sh"
#

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLUSTER_NAME="mcp-helm-test"

# ── Colors ─────────────────────────────────────────────────────────────────────
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
NC='\033[0m'

# Log helpers write to stderr so functions that return a value on stdout can be
# used inside $(...) without the log lines leaking into the captured value.
info()  { echo -e "${GREEN}==>${NC} $*" >&2; }
warn()  { echo -e "${YELLOW}==>${NC} $*" >&2; }
fail()  { echo -e "${RED}==>${NC} $*" >&2; exit 1; }

# ── .env loading ───────────────────────────────────────────────────────────────
load_env() {
  local env_file="${MCP_ENV_FILE:-${REPO_ROOT}/.env}"
  if [[ -f "$env_file" ]]; then
    # shellcheck source=/dev/null
    source "$env_file"
  fi
}

# ── Preflight ──────────────────────────────────────────────────────────────────
require_commands() {
  for cmd in "$@"; do
    command -v "$cmd" >/dev/null 2>&1 || fail "$cmd is required but not installed"
  done
}

require_env() {
  for var in "$@"; do
    [[ -n "${!var:-}" ]] || fail "${var} is required"
  done
}

# ── Kind cluster management ───────────────────────────────────────────────────
ensure_kind_cluster() {
  # Exact-match the name (-x) so "mcp-helm-test-2" does not count as ours, and
  # read via process substitution so grep -q cannot SIGPIPE kind under pipefail.
  if ! grep -qx "$CLUSTER_NAME" < <(kind get clusters 2>/dev/null); then
    info "Creating kind cluster '${CLUSTER_NAME}'..."
    kind create cluster --name "$CLUSTER_NAME"
  else
    info "Using existing kind cluster '${CLUSTER_NAME}'"
  fi
}

# ── Namespace ──────────────────────────────────────────────────────────────────
ensure_namespace() {
  local ns="$1"
  kubectl create namespace "$ns" --dry-run=client -o yaml | kubectl apply -f -
}

# ── Helm install ───────────────────────────────────────────────────────────────
helm_install() {
  local release="$1"
  local chart_path="$2"
  local namespace="$3"
  local timeout="${4:-120}"
  shift 4

  info "Installing chart '${chart_path}'..."
  helm upgrade --install "$release" "$chart_path" \
    --namespace "$namespace" \
    --wait \
    --timeout "${timeout}s" \
    "$@"
}

# ── Pod readiness ──────────────────────────────────────────────────────────────
# Prints only the pod name on stdout. Bash switches errexit off inside $(...), so
# a failure here is only seen by the caller through the return status; call it as
#   POD_NAME=$(wait_for_ready_pod ...) || fail "..."
wait_for_ready_pod() {
  local label="$1"
  local namespace="$2"
  local timeout="${3:-120}"
  local pod_name

  info "Waiting for pod readiness..."
  kubectl wait --for=condition=ready pod \
    -l "$label" \
    --namespace "$namespace" \
    --timeout="${timeout}s" >/dev/null || {
    warn "Pod with label ${label} not ready after ${timeout}s"
    return 1
  }

  pod_name="$(kubectl get pod \
    -l "$label" \
    --namespace "$namespace" \
    -o jsonpath='{.items[0].metadata.name}')" || return 1
  if [[ -z "$pod_name" ]]; then
    warn "No pod found for label ${label}"
    return 1
  fi
  printf '%s' "$pod_name"
}

# ── Port-forward and verify ───────────────────────────────────────────────────
PF_PID=""
PF_LOG_DIR=""
VERIFY_HTTP_CODE=""

# Starts kubectl port-forward in the background. Call it in the current shell,
# never inside $(...): a command substitution waits for every process that holds
# its stdout, and PF_PID would be lost with the subshell, so the EXIT trap could
# not kill the port-forward.
start_port_forward() {
  local pod_name="$1"
  local namespace="$2"
  local container_port="$3"
  local local_port="$4"

  PF_LOG_DIR="$(mktemp -d "${TMPDIR:-/tmp}/mcp-port-forward.XXXXXX")"
  kubectl port-forward "pod/${pod_name}" "${local_port}:${container_port}" \
    --namespace "$namespace" \
    >"${PF_LOG_DIR}/port-forward.log" 2>&1 </dev/null &
  PF_PID=$!
}

stop_port_forward() {
  if [[ -n "$PF_PID" ]] && kill -0 "$PF_PID" 2>/dev/null; then
    kill "$PF_PID" 2>/dev/null || true
    wait "$PF_PID" 2>/dev/null || true
  fi
  PF_PID=""
  if [[ -n "$PF_LOG_DIR" ]]; then
    rm -f "${PF_LOG_DIR}/port-forward.log"
    rmdir "$PF_LOG_DIR" 2>/dev/null || true
    PF_LOG_DIR=""
  fi
}

# Prints the HTTP status of a GET, or 000 if nothing answered. A streaming
# endpoint (SSE) never finishes, so curl exits 28 on --max-time after it has
# already printed the real status; keep that status rather than appending to it.
http_status() {
  local url="$1"
  local max_time="$2"
  local code
  code=$(curl -s -o /dev/null -w '%{http_code}' --max-time "$max_time" "$url" 2>/dev/null) || true
  [[ "$code" =~ ^[0-9]{3}$ ]] || code="000"
  echo "$code"
}

# Port-forwards to the pod and checks the endpoint. The status is returned in
# VERIFY_HTTP_CODE. Call it directly, not in $(...); see start_port_forward.
# Tunables: PF_READY_ATTEMPTS (default 15), PF_READY_INTERVAL seconds (default 1).
verify_endpoint() {
  local pod_name="$1"
  local namespace="$2"
  local container_port="$3"
  local path="$4"
  local local_port="${5:-18080}"
  local attempts="${PF_READY_ATTEMPTS:-15}"
  local interval="${PF_READY_INTERVAL:-1}"
  local url="http://localhost:${local_port}${path}"

  info "Port-forwarding to localhost:${local_port}..."
  start_port_forward "$pod_name" "$namespace" "$container_port" "$local_port"

  # Any HTTP answer means the tunnel is up; only 000 means nothing is listening yet.
  # The status itself (e.g. 5xx) is judged after this loop.
  local i
  for ((i = 1; i <= attempts; i++)); do
    if [[ "$(http_status "$url" 2)" != "000" ]]; then
      break
    fi
    if [[ $i -eq $attempts ]]; then
      warn "Port-forward did not become ready in time, checking port-forward and pod logs..."
      cat "${PF_LOG_DIR}/port-forward.log" >&2 || true
      kubectl logs "$pod_name" --namespace "$namespace" --tail=20 >&2 || true
      fail "Could not connect to server on localhost:${local_port}"
    fi
    sleep "$interval"
  done

  info "Verifying endpoint ${path}..."
  local http_code
  http_code="$(http_status "$url" 5)"

  case "$http_code" in
    2[0-9][0-9] | 307)
      info "Server responded with HTTP ${http_code}"
      ;;
    5[0-9][0-9])
      warn "Server returned HTTP ${http_code}, checking pod logs..."
      kubectl logs "$pod_name" --namespace "$namespace" --tail=30 >&2 || true
      fail "Server is up but failing (HTTP ${http_code} on ${path}); see the pod logs above"
      ;;
    000)
      warn "Unexpected response, checking pod logs..."
      kubectl logs "$pod_name" --namespace "$namespace" --tail=30 >&2 || true
      fail "Server is not responding"
      ;;
    *)
      warn "Server is listening (HTTP ${http_code}) but ${path} may differ — treating as partial pass"
      ;;
  esac

  # shellcheck disable=SC2034 # read by the sourcing script
  VERIFY_HTTP_CODE="$http_code"
}

# ── Cleanup ────────────────────────────────────────────────────────────────────
cleanup_release() {
  local release="$1"
  local namespace="$2"
  local secret_name="${3:-}"

  stop_port_forward
  info "Cleaning up release ${release}..."
  helm uninstall "$release" --namespace "$namespace" 2>/dev/null || true
  if [[ -n "$secret_name" ]]; then
    kubectl delete secret "$secret_name" --namespace "$namespace" 2>/dev/null || true
  fi
  kubectl delete namespace "$namespace" --ignore-not-found 2>/dev/null || true
}
