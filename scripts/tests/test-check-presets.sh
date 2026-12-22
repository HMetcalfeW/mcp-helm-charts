#!/usr/bin/env bash
#
# test-check-presets.sh — Regression tests for scripts/check-presets.sh.
#
# Small fixture charts are built at run time under a mktemp directory and rendered with the
# real helm, not the stub in scripts/tests/stubs/. Helm and ruby are required, as they are
# for the checker itself.
#
# Usage:
#   ./scripts/tests/test-check-presets.sh
#   /bin/bash scripts/tests/test-check-presets.sh      # bash 3.2 on macOS
#
# Optional, to run the tests against another copy of the checker:
#   CHECKER=/path/check-presets.sh
#

set -euo pipefail
export LC_ALL=C

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECKER="${CHECKER:-${TESTS_DIR}/../check-presets.sh}"

if ! command -v helm >/dev/null 2>&1; then
  echo "test-check-presets: helm is required: brew install helm, or see https://helm.sh/docs/intro/install/" >&2
  exit 1
fi

SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/mcp-check-presets-tests.XXXXXX")"
FAILURES=0
CASE_NUM=0
trap 'rm -r "$SCRATCH"' EXIT

# ── Assertions ─────────────────────────────────────────────────────────────────
pass() { echo "  ok   $*"; }
bad()  { echo "  FAIL $*"; FAILURES=$((FAILURES + 1)); }

assert_eq() {
  local want="$1" got="$2" what="$3"
  if [[ "$got" == "$want" ]]; then pass "$what"; else bad "$what (want '${want}', got '${got}')"; fi
}

assert_contains() {
  local haystack="$1" needle="$2" what="$3"
  if [[ "$haystack" == *"$needle"* ]]; then pass "$what"; else bad "$what (missing '${needle}' in: ${haystack})"; fi
}

assert_not_contains() {
  local haystack="$1" needle="$2" what="$3"
  if [[ "$haystack" != *"$needle"* ]]; then pass "$what"; else bad "$what (found '${needle}')"; fi
}

# ── Fixture builders ───────────────────────────────────────────────────────────
ROOT=""
CHARTS=""
OUT=""
RC=0

# obviously dummy digest: 64 times "a"
HEX="$(printf '%64s' '' | tr ' ' a)"
PINNED="registry.example.com/app:1.2.3@sha256:${HEX}"

# The space in the path covers quoting in the checker.
new_case() {
  CASE_NUM=$((CASE_NUM + 1))
  ROOT="${SCRATCH}/case ${CASE_NUM}"
  CHARTS="${ROOT}/charts"
  mkdir -p "$CHARTS"
  echo ""
  echo "case ${CASE_NUM}: $*"
}

# make_chart NAME: a chart with one Deployment whose images come from values
make_chart() {
  local chart="${CHARTS}/$1"
  mkdir -p "${chart}/templates"
  printf 'apiVersion: v2\nname: %s\nversion: 0.1.0\n' "$1" >"${chart}/Chart.yaml"
  printf 'apiVersion: apps/v1\nreplicas: 1\nimage: ""\ninitImage: ""\n' >"${chart}/values.yaml"
  cat >"${chart}/values.schema.json" <<'JSON'
{"type": "object", "properties": {"replicas": {"type": "integer"}, "image": {"type": "string"}}}
JSON
  cat >"${chart}/templates/deployment.yaml" <<'YAML'
{{- if .Values.failRender }}{{ fail "fixture render failure" }}{{ end }}
apiVersion: {{ .Values.apiVersion }}
kind: Deployment
metadata:
  name: fixture
spec:
  replicas: {{ .Values.replicas }}
  selector:
    matchLabels: {app: fixture}
  template:
    metadata:
      labels: {app: fixture}
    spec:
      {{- with .Values.initImage }}
      initContainers:
        - name: init
          image: {{ . | quote }}
      {{- end }}
      {{- if or .Values.image .Values.bareContainer }}
      containers:
        - name: app
          {{- with .Values.image }}
          image: {{ . | quote }}
          {{- end }}
      {{- end }}
      {{- with .Values.ephemeralImage }}
      ephemeralContainers:
        - name: debug
          image: {{ . | quote }}
      {{- end }}
      {{- if or .Values.volumeImage .Values.bareVolume }}
      volumes:
        - name: scratch
          emptyDir: {}
        - name: data
          {{- if .Values.bareVolume }}
          image: {pullPolicy: Always}
          {{- else }}
          image:
            reference: {{ .Values.volumeImage | quote }}
          {{- end }}
      {{- end }}
{{- with .Values.secondImage }}
---
# a Job, because helm renders it after the Deployment (a Pod would come first)
apiVersion: batch/v1
kind: Job
metadata:
  name: second
spec:
  template:
    spec:
      restartPolicy: Never
      containers:
        - name: second
          image: {{ . | quote }}
{{- end }}
{{- with .Values.listImage }}
---
apiVersion: v1
kind: List
metadata:
  name: fixture-list
items:
  - apiVersion: v1
    kind: Pod
    metadata:
      name: listed
    spec:
      containers:
        - name: listed
          image: {{ . | quote }}
{{- end }}
{{- with .Values.extraManifest }}
---
{{ . }}
{{- end }}
YAML
}

# make_preset CHART FILE [LINE...]: a preset holding the given YAML lines
make_preset() {
  local dir="${CHARTS}/$1/presets" file="$2"
  shift 2
  mkdir -p "$dir"
  printf '%s\n' "$@" >"${dir}/${file}"
}

image_preset() { make_preset "$1" "$2" "image: \"$3\""; }

run_check() { OUT="$("$BASH" "$CHECKER" "$@" 2>&1)" && RC=0 || RC=$?; }

expect_pass() {
  run_check "$CHARTS"
  assert_eq 0 "$RC" "$1: exit 0"
  assert_contains "$OUT" "$2" "$1: message"
}

# expect_fail WHAT NEEDLE...
expect_fail() {
  local what="$1" needle
  shift
  run_check "$CHARTS"
  assert_eq 1 "$RC" "${what}: exit 1"
  for needle in "$@"; do
    assert_contains "$OUT" "$needle" "${what}: message"
  done
}

# bad_image WHAT IMAGE REASON: one preset whose only fault is its image
bad_image() {
  new_case "$1"
  make_chart demo
  image_preset demo server.yaml "$2"
  expect_fail "$1" "demo/presets/server.yaml: container 'app': image \"$2\" $3" "0 of 1 presets passed"
}

# ── No presets ─────────────────────────────────────────────────────────────────
new_case "no presets"
make_chart demo
expect_pass "no presets folder" "no presets under"

mkdir "${CHARTS}/demo/presets"
expect_pass "empty presets folder" "no presets under"

# ── Passing presets ────────────────────────────────────────────────────────────
new_case "one good preset"
make_chart demo
make_preset demo server.yaml "# non-ASCII comment: café" "image: \"${PINNED}\""
expect_pass "good preset" "1 of 1 presets passed"

touch "${CHARTS}/demo/presets/.DS_Store"
expect_pass ".DS_Store is ignored" "1 of 1 presets passed"

new_case "default charts directory is ./charts"
make_chart demo
image_preset demo server.yaml "$PINNED"
OUT="$(cd "$ROOT" && "$BASH" "$CHECKER" 2>&1)" && RC=0 || RC=$?
assert_eq 0 "$RC" "no argument: exit 0"
assert_contains "$OUT" "1 of 1 presets passed" "no argument: message"

new_case "registry with a port, tagged and pinned"
make_chart demo
image_preset demo server.yaml "localhost:5000/team/app:1.0@sha256:${HEX}"
expect_pass "registry port" "1 of 1 presets passed"

# ── Helm failures ──────────────────────────────────────────────────────────────
new_case "schema-rejected value"
make_chart demo
make_preset demo server.yaml "image: \"${PINNED}\"" 'replicas: "two"'
expect_fail "schema" "demo/presets/server.yaml: helm lint --strict failed" \
  "demo/presets/server.yaml: helm template failed" "replicas" "0 of 1 presets passed"

new_case "render failure"
make_chart demo
make_preset demo server.yaml "image: \"${PINNED}\"" "failRender: true"
expect_fail "render" "demo/presets/server.yaml: helm template failed" "fixture render failure"

new_case "lint warning on a chart that still renders"
make_chart demo
make_preset demo server.yaml "image: \"${PINNED}\"" "apiVersion: extensions/v1beta1"
expect_fail "lint --strict" "demo/presets/server.yaml: helm lint --strict failed"
assert_not_contains "$OUT" "helm template failed" "lint --strict: the render passed"

# ── Image pins ─────────────────────────────────────────────────────────────────
bad_image "latest tag" "registry.example.com/app:latest@sha256:${HEX}" "uses the latest tag"
bad_image "no tag" "registry.example.com/app@sha256:${HEX}" "has no tag"
bad_image "no tag or digest" "app" "has no tag"
bad_image "empty tag" "app:@sha256:${HEX}" "has no tag"
bad_image "tag that is not a version" "app:stable@sha256:${HEX}" "has a tag that is not a version"
bad_image "tag without digest" "registry.example.com/app:1.2.3" "has no @sha256: digest"
bad_image "short digest" "app:1.2.3@sha256:${HEX%a}" "has a malformed digest"
bad_image "long digest" "app:1.2.3@sha256:${HEX}a" "has a malformed digest"
bad_image "non-hex digest" "app:1.2.3@sha256:${HEX%a}g" "has a malformed digest"
bad_image "other digest algorithm" "app:1.2.3@sha512:${HEX}" "has a malformed digest"
bad_image "registry port is not a tag" "localhost:5000/app@sha256:${HEX}" "has no tag"
bad_image "no repository" ":1.2.3@sha256:${HEX}" "has no repository name"
bad_image "whitespace" "app:1.2.3@sha256:${HEX} " "contains whitespace"
bad_image "malformed tag" "app:1.0+build@sha256:${HEX}" "has a malformed tag"
# 129 characters, one over the limit
LONG_TAG="1$(printf '%128s' '' | tr ' ' x)"
bad_image "tag over 128 characters" "app:${LONG_TAG}@sha256:${HEX}" "has a malformed tag"
# the YAML escapes put a real tab or newline in the image
bad_image "tab in the image" "app:1.2.3@sha256:${HEX}\\t" "contains whitespace"
bad_image "newline in the image" "app:1.2.3\\n@sha256:${HEX}" "contains whitespace"
bad_image "uppercase hex digest" "app:1.2.3@sha256:${HEX//a/A}" "has a malformed digest"
bad_image "tag starting with latest" "app:latest-3@sha256:${HEX}" "uses the latest tag"
bad_image "URL with a template left in it" "https://ghcr.io/X/{{.Values.foo}}:latest-3@sha256:${HEX}" \
  "has a malformed repository name"
bad_image "uppercase path component" "ghcr.io/Org/app:1.2.3@sha256:${HEX}" "has a malformed repository name"
bad_image "empty path component" "ghcr.io//app:1.2.3@sha256:${HEX}" "has a malformed repository name"
bad_image "port that is not a number" "localhost:abc/app:1.2.3@sha256:${HEX}" "has a malformed repository name"
bad_image "path component ending in a separator" "team-/app:1.2.3@sha256:${HEX}" "has a malformed repository name"

new_case "single-component and fully qualified repository names"
make_chart demo
make_preset demo server.yaml "image: \"busybox:1.36.1@sha256:${HEX}\"" \
  "initImage: \"Registry.Example.com:443/my_org/a__b/my-app.x:1.2.3@sha256:${HEX}\""
expect_pass "repository names" "1 of 1 presets passed"

new_case "tag of 128 characters"
make_chart demo
image_preset demo server.yaml "app:${LONG_TAG%x}@sha256:${HEX}"
expect_pass "128-character tag" "1 of 1 presets passed"

# ── Every place an image can be named ──────────────────────────────────────────
new_case "unpinned second rendered document"
make_chart demo
make_preset demo server.yaml "image: \"${PINNED}\"" 'secondImage: "busybox:latest"'
expect_fail "second document" "container 'second': image \"busybox:latest\" uses the latest tag"
assert_not_contains "$OUT" "container 'app'" "second document: the first document is not reported"

new_case "unpinned container inside a kind: List"
make_chart demo
make_preset demo server.yaml "image: \"${PINNED}\"" 'listImage: "busybox:latest"'
expect_fail "kind: List" "container 'listed': image \"busybox:latest\" uses the latest tag"

new_case "unpinned ephemeralContainer"
make_chart demo
make_preset demo server.yaml "image: \"${PINNED}\"" 'ephemeralImage: "busybox:latest"'
expect_fail "ephemeralContainer" "ephemeralContainer 'debug': image \"busybox:latest\" uses the latest tag"

new_case "unpinned image volume"
make_chart demo
make_preset demo server.yaml "image: \"${PINNED}\"" 'volumeImage: "busybox:latest"'
expect_fail "image volume" "volume 'data': image \"busybox:latest\" uses the latest tag"

new_case "image volume with no reference"
make_chart demo
make_preset demo server.yaml "image: \"${PINNED}\"" "bareVolume: true"
expect_fail "bare image volume" "volume 'data': image nil is missing"

new_case "pinned ephemeralContainer and image volume, beside an emptyDir"
make_chart demo
make_preset demo server.yaml "image: \"${PINNED}\"" "ephemeralImage: \"${PINNED}\"" "volumeImage: \"${PINNED}\""
expect_pass "pinned ephemeralContainer and image volume" "1 of 1 presets passed"

# ── YAML in the rendered manifests ─────────────────────────────────────────────
# helm lint --strict wants a name on every document
HEAD="kind: Fixture"$'\n'"  metadata: {name: extra}"

# manifest_preset CHART LINE...: a pinned app container, then LINEs rendered as further YAML
manifest_preset() {
  local chart="$1"
  shift
  make_preset "$chart" server.yaml "image: \"${PINNED}\"" "extraManifest: |" "${@/#/  }"
}

# bad_tag WHAT TAG LINE...: rendered YAML that must be refused for its tag, with no backtrace
bad_tag() {
  local what="$1" tag="$2"
  shift 2
  new_case "$what"
  make_chart demo
  manifest_preset demo "$HEAD" "$@"
  expect_fail "$what" "demo/presets/server.yaml: rendered manifests use the YAML tag \"${tag}\"" \
    "0 of 1 presets passed"
  assert_not_contains "$OUT" "exited with status" "${what}: no backtrace"
}

HIDDEN_LIST="  containers: [{name: hidden, image: \"busybox:latest\"}]"
STD="tag:yaml.org,2002:"

# tags on the mapping that holds the containers
for tag in '!ruby/object' '!ruby/object:Object' '!ruby/object:Probe' '!ruby/object:Date' \
  '!ruby/object:Time' '!ruby/hash:Foo' '!ruby/hash-with-ivars' '!ruby/struct:Foo' \
  '!ruby/array:Foo' '!ruby/regexp' '!foo'; do
  bad_tag "${tag} on a mapping" "$tag" "spec: ${tag}" "$HIDDEN_LIST"
done
bad_tag "!!set on a mapping" "${STD}set" "spec: !!set" "$HIDDEN_LIST"
bad_tag "!!omap on a mapping" "${STD}omap" "spec: !!omap" "$HIDDEN_LIST"
bad_tag "!!str on a mapping" "${STD}str" "spec: !!str" "  str: text" "$HIDDEN_LIST"

# tags on the containers list itself
for tag in '!omap' '!ruby/object:Object' '!ruby/hash:Foo' '!ruby/struct:Foo' '!ruby/array:Foo' \
  '!ruby/regexp' '!foo'; do
  bad_tag "${tag} on a sequence" "$tag" "spec:" "  containers: ${tag}" \
    "    - {name: hidden, image: \"busybox:latest\"}"
done
for name in omap set; do
  bad_tag "!!${name} on a sequence" "${STD}${name}" "spec:" "  containers: !!${name}" \
    "    - {name: hidden, image: \"busybox:latest\"}"
done

bad_tag "!ruby/object on a scalar" '!ruby/object:Probe' "note: !ruby/object:Probe text"
bad_tag "!!str on a scalar" "${STD}str" "a: !!str 1"
bad_tag "!!map on an ordinary mapping" "${STD}map" "e: !!map {f: g}"
bad_tag "tag in a later document" '!foo' "a: 1" "---" "$HEAD" "b: !foo 2"
# the line is counted over all the rendered manifests, from 1
line="$(helm template "${CHARTS}/demo" -f "${CHARTS}/demo/presets/server.yaml" | grep -n 'b: !foo 2')"
assert_contains "$OUT" "\"!foo\" on line ${line%%:*}; tags are not allowed" "tag in a later document: line"
bad_tag "tag with an escaped newline" '!a\nb' "note: !a%0Ab text"
# newline, escape, right-to-left override and é; é stays raw with inspect on every ruby
bad_tag "tag with control and non-ASCII characters" '!a\n\e\u202E\u00E9b' \
  "note: !a%0A%1B%E2%80%AE%C3%A9b text"
assert_not_contains "$OUT" $'\xe2\x80\xae' "tag with control and non-ASCII characters: no raw override"
bad_tag "bare ! tag" '!' "spec: !" "$HIDDEN_LIST"
bad_tag "tag on a mapping key" '!foo' "!foo key: v"
bad_tag "tag on an anchored node" '!foo' "spec: &anchor !foo" "$HIDDEN_LIST"

UNREADABLE="demo/presets/server.yaml: rendered manifests cannot be read as YAML: "

# Helm renders both of these: it turns a float key into a string, and stops reading at "..."
new_case "+.inf in the rendered manifests"
make_chart demo
manifest_preset demo "$HEAD" "+.inf: v"
# Psych 3.1 cannot convert +.inf and later versions can
if ruby -ryaml -e 'YAML.parse("+.inf: v").to_ruby' >/dev/null 2>&1; then
  expect_pass "+.inf" "1 of 1 presets passed"
else
  expect_fail "+.inf" "${UNREADABLE}invalid value for Float(): \"+.inf\"" "0 of 1 presets passed"
  assert_not_contains "$OUT" "exited with status" "+.inf: no backtrace"
fi

new_case "YAML syntax error after a document end marker"
make_chart demo
manifest_preset demo "$HEAD" "a: 1" "..." 'b: "open'
expect_fail "syntax error" "$UNREADABLE" "0 of 1 presets passed"
assert_not_contains "$OUT" "exited with status" "syntax error: no backtrace"
assert_not_contains "$OUT" "helm template failed" "syntax error: the render passed"

new_case "dates, symbols, anchors, merge keys, empty documents, quoted and block strings"
make_chart demo
manifest_preset demo "$HEAD" "date: 2026-12-21" "time: 2026-12-21T10:00:00Z" \
  "local: 2026-12-21 10:00:00 +01:00" "symbol: :sym" \
  "base: &base {name: aliased, image: \"${PINNED}\"}" \
  "spec:" "  containers:" "    - *base" "    - <<: *base" "      name: merged" \
  "---" "---" "# only a comment" "---" "$HEAD" \
  'a: "!!str 1"' "b: '!ruby/object:Probe'" "c: |" "  !foo" "  d: !!map {}" "e: >-" "  !!seq [g]"
expect_pass "ordinary YAML" "1 of 1 presets passed"

new_case "unpinned image in the last of several documents"
make_chart demo
manifest_preset demo "$HEAD" "date: 2026-12-21" "---" "# only a comment" "---" \
  "$HEAD" "spec:" "  containers: [{name: last, image: \"busybox:latest\"}]"
expect_fail "last document" "container 'last': image \"busybox:latest\" uses the latest tag"

new_case "unpinned image reached through an alias and a merge key"
make_chart demo
manifest_preset demo "$HEAD" 'base: &base {image: "busybox:latest"}' \
  "spec:" "  containers:" "    - <<: *base" "      name: merged"
expect_fail "merge key" "container 'merged': image \"busybox:latest\" uses the latest tag"

# ── One plain YAML document ────────────────────────────────────────────────────
IMAGE_LINE="image: \"${PINNED}\""

# bad_document WHAT REASON [LINE...]: one preset that the document check must reject
bad_document() {
  local what="$1" reason="$2"
  shift 2
  new_case "$what"
  make_chart demo
  make_preset demo server.yaml "$@"
  expect_fail "$what" "demo/presets/server.yaml: ${reason}" "0 of 1 presets passed"
}

bad_document "not UTF-8" "is not valid UTF-8" $'# caf\xe9' "$IMAGE_LINE"

# bad_character CODEPOINT BYTES: the character sits in a comment, where only this rule sees it
bad_character() {
  bad_document "character $1" "has a control, invisible or line-break character ($1)" \
    "$IMAGE_LINE" "# a${2}b"
}
bad_character U+000D $'\r'           # lone CR
bad_character U+000C $'\x0c'         # form feed
bad_character U+007F $'\x7f'         # delete
bad_character U+0085 $'\xc2\x85'     # next line
bad_character U+2028 $'\xe2\x80\xa8' # line separator
bad_character U+2029 $'\xe2\x80\xa9' # paragraph separator
bad_character U+FEFF $'\xef\xbb\xbf' # byte-order mark
bad_character U+200B $'\xe2\x80\x8b' # zero-width space
bad_character U+202E $'\xe2\x80\xae' # right-to-left override
bad_character U+3164 $'\xe3\x85\xa4' # Hangul filler: default-ignorable
bad_character U+E000 $'\xee\x80\x80' # private use
bad_character U+FFF9 $'\xef\xbf\xb9' # format character that is not default-ignorable

bad_document "byte-order mark at the start" "has a control, invisible or line-break character (U+FEFF)" \
  $'\xef\xbb\xbf'"$IMAGE_LINE"
# Helm 4 splits these two, and rendered the unpinned second image
bad_document "byte-order mark after ---" "has a control, invisible or line-break character (U+FEFF)" \
  "# c" "---" $'\xef\xbb\xbf''secondImage: "app:latest"' "$IMAGE_LINE"
bad_document "line separator in a --- comment" "has a control, invisible or line-break character (U+2028)" \
  "# c" $'--- # x\xe2\x80\xa8''secondImage: "app:latest"' "$IMAGE_LINE"

MARKER="has a line that starts with ---, ... or %"
bad_document "leading ---" "$MARKER" "---" "$IMAGE_LINE"
bad_document "leading --- with a comment" "$MARKER" "# before" "--- # start" "$IMAGE_LINE"
bad_document "second document that Helm 4 would merge" "$MARKER" "$IMAGE_LINE" "---" 'image: "app:latest"'
bad_document "--- followed by a no-break space" "$MARKER" \
  "$IMAGE_LINE" $'---\xc2\xa0# : x' 'image: "app:latest"'
bad_document "trailing ..." "$MARKER" "$IMAGE_LINE" "..."
bad_document "line starting with % in a quoted string" "$MARKER" "$IMAGE_LINE" 'note: "a' '%b"'
bad_document "%YAML directive" "$MARKER" "%YAML 1.1" "$IMAGE_LINE"

MAPPING="is not one non-empty YAML mapping"
bad_document "only a comment" "$MAPPING" "# only a comment"
bad_document "empty mapping" "$MAPPING" "{}"
bad_document "list" "$MAPPING" "- a"
bad_document "scalar" "$MAPPING" "text"
bad_document "null" "$MAPPING" "null"
bad_document "unclosed quote" "is not valid YAML: " 'image: "app'
bad_document "two flow mappings" "is not valid YAML: " "{image: \"${PINNED}\"}" '{image: "app:latest"}'

new_case "comments first, blank lines, a tab and non-ASCII letters"
make_chart demo
make_preset demo server.yaml "# Zürich, naïve, 日本" "" "#---" "" "$IMAGE_LINE" "" \
  $'note:\t"café Ångström"' "# after"
expect_pass "ordinary preset" "1 of 1 presets passed"

new_case "CRLF line endings"
make_chart demo
make_preset demo server.yaml "# c"$'\r' $'\r' "${IMAGE_LINE}"$'\r'
expect_pass "CRLF" "1 of 1 presets passed"

# bad_ending WHAT REASON TEXT: one preset holding TEXT byte for byte
bad_ending() {
  new_case "$1"
  make_chart demo
  mkdir "${CHARTS}/demo/presets"
  printf '%s' "$3" >"${CHARTS}/demo/presets/server.yaml"
  expect_fail "$1" "demo/presets/server.yaml: $2" "0 of 1 presets passed"
}
NO_NEWLINE="has no final newline"
bad_ending "no final newline" "$NO_NEWLINE" "$IMAGE_LINE"
bad_ending "no final newline after CRLF lines" "$NO_NEWLINE" "# c"$'\r\n'"$IMAGE_LINE"
# Helm 3 reads this tag as pinned, Helm 4 adds a newline to it
bad_ending "image tag in a trailing block string, no final newline" "$NO_NEWLINE" \
  $'image: |\n  '"$PINNED"
bad_ending "empty file" "$MAPPING" ""
assert_not_contains "$OUT" "$NO_NEWLINE" "empty file: no newline reason"

# the first of two bad lines is named, and a CRLF counts as one line break
bad_document "line number of a hidden character" \
  "has a control, invisible or line-break character (U+200B), first on line 3" \
  "$IMAGE_LINE"$'\r' "# clean"$'\r' $'# a\xe2\x80\x8bb' $'# c\xe2\x80\xa8d'
bad_document "line number of a column-0 separator" "${MARKER}, first on line 3" \
  "$IMAGE_LINE" "# clean" "---" "x: 1" "..."

new_case "indented ---, ... and % in a block string"
make_chart demo
make_preset demo server.yaml "$IMAGE_LINE" "note: |" "  ---" "  ..." "  %x"
expect_pass "block string" "1 of 1 presets passed"

new_case "unpinned initContainer beside a pinned container"
make_chart demo
make_preset demo server.yaml "image: \"${PINNED}\"" 'initImage: "busybox:latest"'
expect_fail "initContainer" "initContainer 'init': image \"busybox:latest\" uses the latest tag"
assert_not_contains "$OUT" "container 'app'" "initContainer: the pinned container is not reported"

new_case "pinned initContainer"
make_chart demo
make_preset demo server.yaml "image: \"${PINNED}\"" "initImage: \"${PINNED}\""
expect_pass "pinned initContainer" "1 of 1 presets passed"

new_case "container with no image"
make_chart demo
make_preset demo server.yaml "bareContainer: true"
expect_fail "missing image" "container 'app': image nil is missing"

new_case "no containers rendered"
make_chart demo
make_preset demo server.yaml "replicas: 1"
expect_fail "no images" "rendered no container images"

# ── Entries that would be skipped ──────────────────────────────────────────────
for entry in server.yml .hidden.yaml notes.txt SERVER.YAML Server.yaml -server.yaml \
  my_server.yaml server.v2.yaml "my server.yaml" good.yaml,ct.yaml; do
  new_case "${entry} in presets/"
  make_chart demo
  image_preset demo good.yaml "$PINNED"
  image_preset demo "$entry" "$PINNED"
  expect_fail "$entry" "demo/presets/${entry}: not a preset" "1 of 1 presets passed"
done

new_case "name with digits and hyphens"
make_chart demo
image_preset demo 9-my-server-2.yaml "$PINNED"
expect_pass "digits and hyphens" "1 of 1 presets passed"

new_case "subfolder in presets/"
make_chart demo
mkdir -p "${CHARTS}/demo/presets/nested.yaml"
expect_fail "subfolder" "demo/presets/nested.yaml: not a preset"

new_case "dangling link in presets/"
make_chart demo
mkdir "${CHARTS}/demo/presets"
ln -s missing "${CHARTS}/demo/presets/server.yaml"
expect_fail "dangling link" "demo/presets/server.yaml: symlink not allowed"

new_case "preset that is a link to a good file"
make_chart demo
image_preset demo good.yaml "$PINNED"
printf 'image: "%s"\n' "$PINNED" >"${ROOT}/outside.yaml"
ln -s "${ROOT}/outside.yaml" "${CHARTS}/demo/presets/server.yaml"
expect_fail "linked preset" "demo/presets/server.yaml: symlink not allowed" "1 of 1 presets passed"

new_case "presets/ is a link to a folder of good presets"
make_chart demo
mkdir "${ROOT}/elsewhere"
printf 'image: "%s"\n' "$PINNED" >"${ROOT}/elsewhere/server.yaml"
ln -s "${ROOT}/elsewhere" "${CHARTS}/demo/presets"
expect_fail "linked presets folder" "demo/presets: symlink not allowed"

new_case "presets/ is a dangling link"
make_chart demo
ln -s missing "${CHARTS}/demo/presets"
expect_fail "dangling presets folder" "demo/presets: symlink not allowed"

new_case "presets is a file"
make_chart demo
touch "${CHARTS}/demo/presets"
expect_fail "presets file" "demo/presets: not a directory"

# ── Reporting ──────────────────────────────────────────────────────────────────
new_case "every failing preset is reported, across charts"
make_chart alpha
make_chart beta
image_preset alpha bad.yaml "app:latest"
image_preset alpha good.yaml "$PINNED"
image_preset beta bad.yaml "app:1.0"
expect_fail "two bad presets" "alpha/presets/bad.yaml: container 'app'" \
  "beta/presets/bad.yaml: container 'app'" "1 of 3 presets passed"

# ── Usage and tools ────────────────────────────────────────────────────────────
new_case "bad usage"
run_check "${ROOT}/nowhere"
assert_eq 2 "$RC" "missing charts directory: exit 2"
assert_contains "$OUT" "not a directory" "missing charts directory: message"
run_check "$CHARTS" extra
assert_eq 2 "$RC" "two arguments: exit 2"
assert_contains "$OUT" "usage:" "two arguments: message"

new_case "helm missing"
mkdir "${ROOT}/empty-bin"
OUT="$(PATH="${ROOT}/empty-bin" "$BASH" "$CHECKER" "$CHARTS" 2>&1)" && RC=0 || RC=$?
assert_eq 1 "$RC" "no helm: exit 1"
assert_contains "$OUT" "brew install helm" "no helm: install command"

new_case "ruby missing"
mkdir "${ROOT}/bin"
ln -s "$(command -v helm)" "${ROOT}/bin/helm"
OUT="$(PATH="${ROOT}/bin" "$BASH" "$CHECKER" "$CHARTS" 2>&1)" && RC=0 || RC=$?
assert_eq 1 "$RC" "no ruby: exit 1"
assert_contains "$OUT" "apt install ruby" "no ruby: install command"

new_case "ruby crashes"
make_chart demo
image_preset demo server.yaml "$PINNED"
mkdir "${ROOT}/bin"
printf '#!/bin/sh\necho "fake ruby crash" >&2\nexit 3\n' >"${ROOT}/bin/ruby"
chmod +x "${ROOT}/bin/ruby"
OUT="$(PATH="${ROOT}/bin:${PATH}" "$BASH" "$CHECKER" "$CHARTS" 2>&1)" && RC=0 || RC=$?
assert_eq 1 "$RC" "ruby crash: exit 1"
assert_contains "$OUT" "the document check exited with status 3" "ruby crash: document check"
assert_contains "$OUT" "the image check exited with status 3" "ruby crash: image check"
assert_contains "$OUT" "fake ruby crash" "ruby crash: its stderr is shown"

# ── Cleanup ────────────────────────────────────────────────────────────────────
new_case "temporary files are removed"
make_chart demo
image_preset demo server.yaml "$PINNED"
mkdir "${ROOT}/tmp"
OUT="$(TMPDIR="${ROOT}/tmp" "$BASH" "$CHECKER" "$CHARTS" 2>&1)" && RC=0 || RC=$?
assert_eq 0 "$RC" "cleanup: exit 0"
assert_eq "" "$(ls -A "${ROOT}/tmp")" "cleanup: TMPDIR left empty"

# ── Result ─────────────────────────────────────────────────────────────────────
echo ""
if [[ $FAILURES -gt 0 ]]; then
  echo "test-check-presets: ${FAILURES} assertion(s) failed"
  exit 1
fi
echo "test-check-presets: all assertions passed (${CASE_NUM} cases)"
