#!/usr/bin/env bash
# Tests for scripts/check-release-notes.sh, on fake charts. CHECKER=/path runs them against another copy.
# shellcheck disable=SC2016 # each row's change is eval'd inside its fixture
set -euo pipefail

checker="${CHECKER:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/check-release-notes.sh}"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/check-release-notes.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
failures=0

# chart DIR LINE...: write charts/DIR/Chart.yaml
chart() {
  mkdir -p "charts/$1"
  printf '%s\n' "${@:2}" >"charts/$1/Chart.yaml"
}
demo() { chart demo "$@"; }
# note NAME-VERSION [LINE...]: write docs/releases/NAME-VERSION.md
note() { printf '%s\n' "${@:2}" >"docs/releases/$1.md"; }
# sized BYTES: give demo notes of that size
sized() { head -c "$1" /dev/zero | tr '\0' a >docs/releases/demo-0.1.0.md; }

# row STATUS WANT CHANGE [ARG...]: apply CHANGE to a good tree, then run with ARG. Status 0: stdout is
# exactly WANT. Otherwise stderr contains WANT and stdout is empty.
row() {
  local status="$1" want="$2" change="$3" out err got=0 ok=1
  shift 3
  cd "$tmp"
  rm -rf work
  mkdir -p work/docs/releases
  cd work
  demo 'name: demo' 'version: 0.1.0'
  note demo-0.1.0 '## Highlights'
  eval "$change"
  out="$(PATH="${run_path:-$PATH}" "$BASH" "$checker" "$@" 2>"$tmp/err")" || got=$?
  err="$(<"$tmp/err")"
  if [[ $status == 0 ]]; then
    [[ $got == 0 && $out == "$want" ]] || ok=0
  else
    [[ $got == "$status" && $err == *"$want"* && -z $out ]] || ok=0
  fi
  if ((!ok)); then
    echo "FAIL ${change} $*: want ${status} '${want}', got ${got}: stdout '${out}' stderr '${err}'"
    failures=$((failures + 1))
  fi
}

nl=$'\n'
two='chart other "name: other" "version: 1.0.0+b.1"'
missing='docs/releases/demo-0.1.0.md: missing'
empty='docs/releases/demo-0.1.0.md: empty'

row 0 'demo-0.1.0' ':'
row 0 "demo-0.1.0${nl}other-1.0.0+b.1" "$two; note other-1.0.0+b.1 text"
row 0 'demo-0.1.0' 'note demo-0.0.9; mkdir charts/no-chart'
row 0 'demo-0.1.0' 'mv charts c; mv docs/releases n' c n
row 0 'demo-0.1.0' 'sized 125000'

row 1 "$missing" 'rm docs/releases/demo-0.1.0.md'
row 1 "$missing" 'mv docs/releases/demo-0.1.0.md docs/releases/demo-0.0.9.md'
row 1 "$missing" 'mv docs/releases/demo-0.1.0.md docs/releases/demo.md'
row 1 "$missing" 'rm docs/releases/demo-0.1.0.md; mkdir docs/releases/demo-0.1.0.md'
row 1 "$empty" ': >docs/releases/demo-0.1.0.md'
row 1 "$empty" 'printf " \t\r\n\n" >docs/releases/demo-0.1.0.md'
row 1 '125001 bytes' 'sized 125001'
# every chart is checked, and a good one is not listed when another fails
row 1 'docs/releases/other-1.0.0+b.1.md: missing' "$two"
row 1 "$missing: write the release notes of demo 0.1.0${nl}docs/releases/other-1.0.0+b.1.md: missing" \
  "$two; rm docs/releases/demo-0.1.0.md"

for bad in 'version: 1.2' 'version: "0.1.0 x"' 'version: "0.1.0\n"' 'version: "../0.1.0"' 'other: 1'; do
  row 1 'name and version must be strings' "demo 'name: demo' '${bad}'"
done
row 1 'name and version must be strings' 'demo "name: a/b" "version: 0.1.0"'
row 1 'name and version must be strings' 'demo "- a list"'
row 1 'cannot be read as YAML' 'demo "name: [demo"'
row 1 'no charts' 'rm -rf charts'
row 1 'usage:' ':' charts docs/releases extra
mkdir "$tmp/empty"
run_path="$tmp/empty"
row 1 'ruby not found' ':'

if ((failures)); then
  echo "test-check-release-notes: ${failures} failed"
  exit 1
fi
echo "test-check-release-notes: all passed"
