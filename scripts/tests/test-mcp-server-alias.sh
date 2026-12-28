#!/usr/bin/env bash
# Tests mcp-server as an aliased dependency, whose container takes the alias as its name.
# helm-unittest cannot override the chart name. CHART=/path runs it against another copy.
set -euo pipefail

chart="${CHART:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/charts/mcp-server}"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/mcp-server-alias.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

mkdir -p "$tmp/charts" "$tmp/src"
# The library is beside the chart; build a copy, so the chart's own charts/ is neither needed nor changed.
cp -R "$chart" "$tmp/src/mcp-server"
cp -R "$chart/../mcp-common" "$tmp/src/mcp-common"
helm dependency build "$tmp/src/mcp-server" --skip-refresh >/dev/null
cp -R "$tmp/src/mcp-server" "$tmp/charts/mcp-server"
cat >"$tmp/Chart.yaml" <<'YAML'
apiVersion: v2
name: parent
version: 0.1.0
dependencies:
  - name: mcp-server
    version: ">=0.0.0"
    alias: proxy
YAML

# render NAME: the parent chart with an extra container of that name
render() {
  helm template t "$tmp" --set proxy.command=x \
    --set "proxy.extraContainers[0].name=$1" --set 'proxy.extraContainers[0].image=busybox:1' 2>&1
}

fail() {
  echo "FAIL: $1" >&2
  exit 1
}

out="$(render mcp-server)" || fail "the chart name is free under an alias, but was refused: $out"
if out="$(render proxy)"; then fail "a container with the alias as its name was accepted"; fi
grep -qF 'the container name "proxy" is already in use' <<<"$out" || fail "wrong message: $out"
echo "ok: container names follow the dependency alias"
