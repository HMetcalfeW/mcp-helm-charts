#!/usr/bin/env bash
# Tests for scripts/check-presets.sh, on a fake chart. CHECKER=/path runs them against another copy.
# shellcheck disable=SC2016 # each row's change is eval'd inside its fixture
set -euo pipefail

checker="${CHECKER:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/check-presets.sh}"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/check-presets.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
failures=0
hex="$(printf '%64s' '' | tr ' ' a)" # an obviously dummy digest
pinned="registry.example.com:5000/app:1.2.3@sha256:${hex}"
presets=charts/demo/presets
good="${presets}/good.yaml"

mkdir -p "$tmp/chart/templates"
printf 'apiVersion: v2\nname: demo\nversion: 0.1.0\n' >"$tmp/chart/Chart.yaml"
printf 'apiVersion: apps/v1\n' >"$tmp/chart/values.yaml"
cat >"$tmp/chart/templates/all.yaml" <<'YAML'
{{- if .Values.failRender }}{{ fail "fixture render failure" }}{{ end }}
apiVersion: {{ .Values.apiVersion }}
kind: Deployment
metadata: {name: demo}
spec:
  selector: {matchLabels: {app: demo}}
  template:
    metadata: {labels: {app: demo}}
    spec:
      {{- with .Values.image }}
      containers: [{name: app, image: {{ . | quote }}{{ with $.Values.lastImage }}, image: {{ . | quote }}{{ end }}}]
      {{- end }}
      {{- with .Values.volumeImage }}
      volumes: [{name: data, image: {reference: {{ . | quote }}{{ with $.Values.lastRef }}, reference: {{ . | quote }}{{ end }}}}]
      {{- end }}
{{ with .Values.hookImage }}
---
apiVersion: v1
kind: Pod
metadata: {name: demo-test, annotations: {helm.sh/hook: test}}
spec:
  containers: [{name: test, image: {{ . | quote }}}]
{{ end }}
YAML

preset() { printf '%s\n' "$@" >"$good"; }
native() { preset 'mode: native' "$@"; }

# row STATUS CHANGE WANT...: apply CHANGE to a good chart; expect STATUS and every WANT in the output
row() {
  local status="$1" change="$2" out got=0 want
  shift 2
  cd "$tmp"
  rm -rf charts
  mkdir -p "$presets"
  cp -R chart/. charts/demo
  native "image: ${pinned}"
  eval "$change"
  out="$(PATH="${run_path:-$PATH}" "$BASH" "$checker" 2>&1)" || got=$?
  for want in "$@"; do
    if [[ $got != "$status" || $out != *"$want"* ]]; then
      echo "FAIL ${change}: want ${status} '${want}', got ${got}: ${out}"
      failures=$((failures + 1))
    fi
  done
}

row 0 'native "image: $pinned" "hookImage: $pinned" "volumeImage: $pinned"' '1 presets OK'
row 0 'rm -r "$presets"' '0 presets OK'
for name in Upper.yaml my_server.yaml .hidden.yaml notes.txt; do
  row 1 "cp '$good' '$presets/$name'" "${presets}/${name}: not a preset"
done
row 1 'mkdir "$presets/sub.yaml"' "${presets}/sub.yaml: not a preset"
row 1 'ln -s good.yaml "$presets/link.yaml"' "${presets}/link.yaml: not a preset"
row 1 'rm -r "$presets"; touch "$presets"' "${presets}: not a directory"
row 1 'native "image: $pinned" "apiVersion: extensions/v1beta1"' "${good}: helm lint failed"
row 1 'native "image: $pinned" "failRender: true"' "${good}: helm template failed" 'fixture render failure'
row 1 'preset "image: $pinned"' "${good}: must set mode: native"
row 1 'preset "mode: supergateway" "image: $pinned"' "${good}: must set mode: native"
row 1 'native "image: $pinned" --- "mode: supergateway"' "${good}: must set mode: native"
for image in "app:latest@sha256:$hex" "app:latest-3@sha256:$hex" "app:stable@sha256:$hex" "app@sha256:$hex" \
  "localhost:5000/app@sha256:$hex" app:1.2.3 "app:1.2.3@sha256:${hex%a}" \
  "app:1.2.3@sha256:${hex}a" "app:1.2.3@sha256:${hex%a}g"; do
  row 1 "native 'image: $image'" "${good}: image \"${image}\" needs a version tag"
done
row 1 'native "image: $pinned" "hookImage: busybox:1.0"' "${good}: image \"busybox:1.0\""
row 1 'native "image: $pinned" "volumeImage: busybox:1.0"' "${good}: image \"busybox:1.0\""
row 1 'native "image: $pinned" "lastImage: app:2" "volumeImage: $pinned" "lastRef: app:3"' 'image "app:2"' 'image "app:3"'
row 1 'native' "${good}: rendered no image"
row 1 'native "image: app"; cp "$good" "$presets/two.yaml"' "${good}: image \"app\"" "${presets}/two.yaml: image"
row 1 'rm -r charts' 'charts: not a directory'

mkdir "$tmp/empty" "$tmp/no-helm"
for tool in ruby uname; do ln -s "$(command -v "$tool")" "$tmp/no-helm/$tool"; done # system ruby runs uname
run_path="$tmp/empty"
row 1 ':' 'ruby not found'
run_path="$tmp/no-helm"
row 1 ':' 'helm not found'

if ((failures)); then
  echo "test-check-presets: ${failures} failed"
  exit 1
fi
echo "test-check-presets: all passed"
