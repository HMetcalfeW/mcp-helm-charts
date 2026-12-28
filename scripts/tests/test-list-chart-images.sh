#!/usr/bin/env bash
# Tests for scripts/list-chart-images.sh, on fake charts. LISTER=/path runs them against another copy.
# shellcheck disable=SC2016 # each row's change is eval'd inside its fixture
set -euo pipefail

lister="${LISTER:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/list-chart-images.sh}"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/list-chart-images.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
failures=0
repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

digest="$(printf '%064d' 1)"
server="example/server:1.0.0@sha256:$digest"
helper="registry.example.com:5000/a/b/helper:v2-uvx@sha256:$digest"

# chart DIR TYPE [IMAGE_NAME IMAGE]...: write charts/DIR/Chart.yaml; without images it has no annotation
chart() {
  local dir="$1" type="$2"
  shift 2
  mkdir -p "charts/$dir"
  {
    printf 'name: %s\ntype: %s\n' "$dir" "$type"
    if (($#)); then
      printf 'annotations:\n  artifacthub.io/images: |\n'
      while (($#)); do
        printf '    - name: %s\n      image: %s\n' "$1" "$2"
        shift 2
      done
    fi
  } >"charts/$dir/Chart.yaml"
}
# annotation LINE: give the chart demo this artifacthub.io/images text
annotation() {
  printf 'name: demo\ntype: application\nannotations:\n  artifacthub.io/images: |\n    %s\n' "$1" >charts/demo/Chart.yaml
}

# row STATUS WANT CHANGE [ARG...]: apply CHANGE to a tree with a library and two charts, then run with ARG.
# Status 0: stdout is exactly WANT. Otherwise stdout is empty and stderr contains WANT.
row() {
  local status="$1" want="$2" change="$3" out err got=0 ok=1
  shift 3
  cd "$tmp"
  rm -rf work
  mkdir work
  cd work
  chart common library
  chart demo application server "$server" helm-test "$helper"
  chart other application helm-test "$helper"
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
demo_lines="demo server $server${nl}demo helm-test $helper"
all="$demo_lines${nl}other helm-test $helper"

# the same image in two charts is one line for each; the library adds none
row 0 "$all" ':'
row 0 "$all" 'mv charts elsewhere' elsewhere
row 0 "$all" 'chart demo application server "$server" helm-test "$helper" server "$server"'
row 0 "common base $server${nl}$all" 'chart common library base "$server"'
# a chart with no type is an application
row 0 "$all" 'sed "/^type:/d" charts/demo/Chart.yaml >new && mv new charts/demo/Chart.yaml'

row 1 'charts/demo/Chart.yaml: artifacthub.io/images lists no image' 'chart demo application'
row 1 'charts/demo/Chart.yaml: artifacthub.io/images lists no image' 'annotation "[]"'
row 1 'charts/demo/Chart.yaml: artifacthub.io/images lists no image' 'sed "/^type:/d" charts/demo/Chart.yaml >new; chart demo ""; grep -v "^type:" charts/demo/Chart.yaml >new; mv new charts/demo/Chart.yaml'
# only a library is left, so the whole list is empty
row 1 'charts: no chart lists an image' 'rm -r charts/demo charts/other'
row 1 'charts: no charts' 'rm -r charts'
row 1 'charts: no charts' 'rm charts/*/Chart.yaml'

row 1 'charts/demo/Chart.yaml: artifacthub.io/images is not a list' 'annotation "name: server"'
row 1 'charts/demo/Chart.yaml: artifacthub.io/images is not a list' 'annotation "# nothing"'
row 1 'is not a mapping' 'annotation "- server"'
row 1 'charts/demo/Chart.yaml: cannot be read' 'annotation "- name: ["'
row 1 'charts/demo/Chart.yaml: cannot be read' 'echo "name: [" >charts/demo/Chart.yaml'
row 1 'charts/demo/Chart.yaml: not a mapping' 'echo "- name: demo" >charts/demo/Chart.yaml'
row 1 'charts/demo/Chart.yaml: name nil' 'echo "type: application" >charts/demo/Chart.yaml'
row 1 'image name nil' 'annotation "- image: $server"'
row 1 'image nil' 'annotation "- name: server"'
# a later chart's failure must not leave the earlier one on stdout
row 1 'charts/other/Chart.yaml: artifacthub.io/images lists no image' 'chart other application'

# each image needs a tag and a sha256 digest
for bad in example/server example/server:1.0.0 "example/server@sha256:$digest" "localhost:5000/server@sha256:$digest" \
  "example/server:1.0.0@sha256:${digest%?}" "example/server:1.0.0@sha256:${digest}0" \
  "-x/server:1.0.0@sha256:$digest" "\"example/server :1.0.0@sha256:$digest\"" \
  "\"example/server:1.0.0@sha256:$digest x\"" "\"example/server:1.0.0@sha256:$digest\\nx\"" \
  "example/\$(x):1.0.0@sha256:$digest"; do
  row 1 'charts/demo/Chart.yaml: image "' "chart demo application server '$bad'"
done
row 1 'charts/demo/Chart.yaml: image name "a b" is not allowed' 'chart demo application "a b" "$server"'
row 1 'charts/demo/Chart.yaml: name "a b" is not allowed' 'sed "s/^name: demo/name: a b/" charts/demo/Chart.yaml >new && mv new charts/demo/Chart.yaml'

row 1 'usage:' ':' charts extra
mkdir "$tmp/empty"
run_path="$tmp/empty"
row 1 'ruby not found' ':'
run_path=''

# this repository's own charts
if ! listed="$("$BASH" "$lister" "$repo/charts")" || [[ $listed != *'mcp-server supergateway supercorp/supergateway:'* ]]; then
  echo "FAIL ${repo}/charts: the list has no supergateway image: '${listed}'"
  failures=$((failures + 1))
fi

if ((failures)); then
  echo "test-list-chart-images: ${failures} failed"
  exit 1
fi
echo "test-list-chart-images: all passed"
