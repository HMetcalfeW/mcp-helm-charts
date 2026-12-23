#!/usr/bin/env bash
# Tests for scripts/list-unpublished-charts.sh, on fake charts. LISTER=/path runs them against another copy.
# shellcheck disable=SC2016 # each row's change is eval'd inside its fixture
set -euo pipefail

lister="${LISTER:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/list-unpublished-charts.sh}"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/list-unpublished.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
failures=0

# chart DIR LINE...: write charts/DIR/Chart.yaml
chart() {
  mkdir -p "charts/$1"
  printf '%s\n' "${@:2}" >"charts/$1/Chart.yaml"
}
demo() { chart demo "$@"; }
other() { chart other "$@"; }
index() { printf '%s\n' "$@" >index.yaml; }

# row STATUS WANT CHANGE [ARG...]: apply CHANGE to a published tree, then run with ARG (default index.yaml).
# Status 0: stdout is exactly WANT. Otherwise stdout is empty and stderr contains WANT.
row() {
  local status="$1" want="$2" change="$3" out err got=0 ok=1
  shift 3
  (($#)) || set -- index.yaml
  cd "$tmp"
  rm -rf work
  mkdir work
  cd work
  demo 'name: demo' 'version: 0.3.2'
  other 'name: other' 'version: 1.0.0'
  index 'apiVersion: v1' 'entries:' \
    '  demo:' '  - {version: 0.3.2, created: "2026-01-02T03:04:05.6Z"}' '  - {version: 0.3.1}' \
    '  other:' '  - version: 1.0.0' '    created: 2026-01-02T03:04:05Z' \
    '  gone:' '  - {version: 9.9.9}'
  eval "$change"
  out="$(PATH="${run_path:-$PATH}" "$BASH" "$lister" "$@" 2>"$tmp/err")" || got=$?
  err="$(<"$tmp/err")"
  if [[ $status == 0 ]]; then
    [[ $got == 0 && $out == "$want" ]] || ok=0
  else
    [[ $got == "$status" && -z $out && $err == *"$want"* ]] || ok=0
  fi
  if ((!ok)); then
    echo "FAIL ${change}: want ${status} '${want}', got ${got}: stdout '${out}' stderr '${err}'"
    failures=$((failures + 1))
  fi
}

nl=$'\n'
row 0 '' ':'
row 0 '' 'mv charts elsewhere' index.yaml elsewhere
row 0 'demo=0.4.0' 'demo "name: demo" "version: 0.4.0"'
row 0 "demo=0.4.0${nl}other=1.1.0" 'demo "name: demo" "version: 0.4.0"; other "name: other" "version: 1.1.0"'
row 0 'new=0.1.0' 'chart new "name: new" "version: 0.1.0"'
row 0 'demo=0.3.2' 'index "entries:" "  demo: [{version: 0.3.2-rc.1}]" "  other: [{version: 1.0.0}]"'
row 0 'demo=0.3.2' 'index "entries:" "  demo-x: [{version: 0.3.2}]" "  other: [{version: 1.0.0}, {version: 0.3.2}]"'
row 0 "demo=0.3.2${nl}other=1.0.0" 'index "entries: {}"'
row 0 'demo=1.0.0-rc.1+b_2' 'demo "name: demo" "version: 1.0.0-rc.1+b_2"'
# listed, though not first in the index and lower than the highest
row 0 '' 'demo "name: demo" "version: 0.3.1"'
# numbers, not text: 0.10.0 is higher than 0.9.0
row 0 'demo=0.10.0' 'demo "name: demo" "version: 0.10.0"; index "entries:" "  demo: [{version: 0.9.0}]" "  other: [{version: 1.0.0}]"'
row 0 'demo=0.3.3' 'demo "name: demo" "version: 0.3.3"; index "entries:" "  demo: [{version: 0.3.2}]" "  other: [{version: 1.0.0}, {version: 5.0.0}]"'
# prerelease and build parts are ignored
row 0 'demo=0.3.2-rc.1' 'demo "name: demo" "version: 0.3.2-rc.1"'
row 0 'demo=0.3.2+2' 'demo "name: demo" "version: 0.3.2+2"'

# lower than a published version of the same chart
lower() { # CHART_VERSION INDEX_VERSION...
  local releases
  releases="$(printf '{version: "%s"}, ' "${@:2}")"
  row 1 "demo $1 is lower than \"${!#}\"" "demo 'name: demo' 'version: $1'; index 'entries:' '  demo: [${releases}]' '  other: [{version: 1.0.0}]'"
}
lower 0.3.0 0.3.2
lower 0.9.0 0.10.0
lower 0.3.9 0.3.10
lower 9.0.0 10.0.0
lower 0.4.0 0.3.1 0.5.0 # the highest is not first
lower 0.3.2 0.3.3-rc.1
row 1 'demo 0.3.0 is lower than "0.3.2"' 'demo "name: demo" "version: 0.3.0"'
# an earlier chart's new version must not be left on stdout
row 1 'other 0.9.0 is lower than "1.0.0"' 'demo "name: demo" "version: 0.4.0"; other "name: other" "version: 0.9.0"'

row 1 'charts: no charts' 'rm -r charts'
row 1 'charts: no charts' 'rm charts/*/Chart.yaml'
row 1 'index.yaml: cannot be read' 'rm index.yaml'
row 1 'index.yaml: cannot be read' 'rm index.yaml; mkdir index.yaml'
row 1 'index.yaml: cannot be read' 'index "entries: ["'
row 1 'index.yaml: cannot be read' 'printf "\377\n" >index.yaml'
for text in '' 'apiVersion: v1' 'entries:' 'entries: []' '<html>Not found</html>' '- entries' 'entries'; do
  row 1 'not a Helm index' "index '$text'"
done
for releases in '' ' 0.3.2' ' [0.3.2]' ' {version: 0.3.2}'; do
  row 1 'entries.demo is not a list of releases' "index 'entries:' '  demo:${releases}'"
done

row 1 'charts/demo/Chart.yaml: cannot be read' 'demo "name: ["'
row 1 'charts/demo/Chart.yaml: not a mapping' 'demo "- name: demo"'
row 1 'charts/demo/Chart.yaml: version nil' 'demo "name: demo"'
row 1 'charts/demo/Chart.yaml: name nil' 'demo "version: 0.3.2"'
row 1 'name ""' 'demo "name: \"\"" "version: 0.3.2"'
row 1 'version 1.2 must' 'demo "name: demo" "version: 1.2"'
row 1 'name true must' 'demo "name: on" "version: 0.3.2"'
# a later chart's failure must not leave the earlier one on stdout
row 1 'charts/other/Chart.yaml: version nil' 'demo "name: demo" "version: 0.4.0"; other "name: other"'
# YAML double-quoted scalars: \n is a real newline in the value
for bad in 'x\nfoo=1' 'x\n' '\nx' 'x y' 'x=y' 'x/y' 'x$(y)' 'x`y`' 'x%0Ay' 'x<y' 'é'; do
  row 1 'charts/demo/Chart.yaml: name "' "demo 'name: \"${bad}\"' 'version: 0.3.2'"
  row 1 'charts/demo/Chart.yaml: version "' "demo 'name: demo' 'version: \"${bad}\"'"
done

row 1 'usage:' ':' index.yaml charts extra
row 1 'usage:' 'set --' # no arguments
mkdir "$tmp/empty"
run_path="$tmp/empty"
row 1 'ruby not found' ':'

if ((failures)); then
  echo "test-list-unpublished-charts: ${failures} failed"
  exit 1
fi
echo "test-list-unpublished-charts: all passed"
