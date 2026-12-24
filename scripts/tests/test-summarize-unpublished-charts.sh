#!/usr/bin/env bash
# Tests for scripts/summarize-unpublished-charts.sh, on fake charts. SUMMARIZER=/path runs them against another copy.
# shellcheck disable=SC2016,SC2034 # each row's change is eval'd inside its fixture, and reads its variables there
set -euo pipefail

summarizer="${SUMMARIZER:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/summarize-unpublished-charts.sh}"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/summarize-unpublished.XXXXXX")"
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
# note NAME-VERSION [LINE...]: write docs/releases/NAME-VERSION.md
note() { printf '%s\n' "${@:2}" >"docs/releases/$1.md"; }
# raised: demo 0.4.0, not yet published, with its notes and a changelog annotation, which is not shown
raised() {
  demo 'name: demo' 'version: 0.4.0' 'annotations:' '  artifacthub.io/changes: |' '    - kind: added'
  note demo-0.4.0 "${text[@]}"
  list='demo=0.4.0'
}
# sized BYTES: notes of that size for demo 0.4.0
sized() { head -c "$1" /dev/zero | tr '\0' a >docs/releases/demo-0.4.0.md; }

# row STATUS WANT CHANGE [ARG...]: apply CHANGE to a published tree, then run with ARG (default index.yaml)
# and $list as CHARTS. Status 0: stdout is exactly WANT. Otherwise stderr contains WANT and stdout links nothing.
row() {
  local status="$1" want="$2" change="$3" out err got=0 ok=1
  shift 3
  (($#)) || set -- index.yaml
  cd "$tmp"
  rm -rf work
  mkdir -p work/docs/releases
  cd work
  list=''
  demo 'name: demo' 'version: 0.3.2'
  other 'name: other' 'version: 1.0.0'
  index 'apiVersion: v1' 'entries:' \
    '  demo:' '  - {version: 0.3.2, created: "2026-01-02T03:04:05.6Z"}' '  - {version: 0.3.1}' \
    '  other:' '  - version: 1.0.0' '    created: 2026-01-02T03:04:05Z'
  eval "$change"
  out="$(CHARTS="$list" GITHUB_SERVER_URL=https://host.test GITHUB_REPOSITORY=o/r GITHUB_SHA=abc123 \
    PATH="${run_path:-$PATH}" "$BASH" "$summarizer" "$@" 2>"$tmp/err")" || got=$?
  err="$(<"$tmp/err")"
  if [[ $status == 0 ]]; then
    [[ $got == 0 && $out == "$want" ]] || ok=0
  else
    [[ $got == "$status" && $err == *"$want"* && $out != *'Last published'* ]] || ok=0
  fi
  if ((!ok)); then
    echo "FAIL ${change}: want ${status} '${want}', got ${got}: stdout '${out}' stderr '${err}'"
    failures=$((failures + 1))
  fi
}

# section NAME VERSION LAST LINE...: the expected block for one chart, LINE... being its notes
section() {
  local last='Last published: none, this is the first release'
  [[ -z $3 ]] || last="Last published: $3 ([diff since that release](https://host.test/o/r/compare/$1-$3...abc123))"
  printf '\n### %s %s\n\n%s\n\n' "$1" "$2" "$last"
  printf '%s\n' "${@:4}"
}
title='## To be published'
nl=$'\n'
# Markdown that must reach the summary as written
text=('## Highlights' '' '- **Bold** · [link](https://host.test/x)' '' '```bash' '    helm upgrade' '```' '' '| a |' '|---|')

row 0 'Nothing to publish: the index lists every chart version.' ':'
row 0 "${title}${nl}$(section demo 0.4.0 0.3.2 "${text[@]}")" 'raised'
row 0 "${title}${nl}$(section new 0.1.0 '' 'First release')" \
  'chart new "name: new" "version: 0.1.0"; note new-0.1.0 "First release"; list=new=0.1.0'
row 0 "${title}${nl}$(section demo 0.4.0 0.3.2 'No final newline')" \
  'raised; printf "No final newline" >docs/releases/demo-0.4.0.md'
row 0 "${title}${nl}$(section demo 0.4.0 0.3.2 "${text[@]}")${nl}$(section other 1.1.0 1.0.0 'Other notes')" \
  'raised; other "name: other" "version: 1.1.0"; note other-1.1.0 "Other notes"; list="demo=0.4.0 other=1.1.0"'
# only the notes of a listed version are read
row 0 "${title}${nl}$(section demo 0.4.0 0.3.2 "${text[@]}")" 'raised; note other-1.0.0 "Old notes"'
row 0 "${title}${nl}$(section demo 0.4.0 0.3.2 "$(printf '%125000s' '' | tr ' ' a)")" 'raised; sized 125000'

bad_notes='docs/releases/demo-0.4.0.md: missing, empty or over'
row 1 "$bad_notes" 'raised; rm docs/releases/demo-0.4.0.md'
row 1 "$bad_notes" 'raised; mv docs/releases/demo-0.4.0.md docs/releases/demo-0.3.2.md'
row 1 "$bad_notes" 'raised; rm docs/releases/demo-0.4.0.md; mkdir docs/releases/demo-0.4.0.md'
row 1 "$bad_notes" 'raised; : >docs/releases/demo-0.4.0.md'
row 1 "$bad_notes" 'raised; printf " \r\n\t\n" >docs/releases/demo-0.4.0.md'
row 1 "$bad_notes" 'raised; sized 125001'

# the index's highest version goes into a link, so anything unusual in it stops the run
for bad in '"0.3.2) [x](https://bad.test"' '"<img src=x>"' '"0.3.2\n# x"' '"0.3.2\n"' '"a b"' '1.2'; do
  row 1 'index.yaml: unsafe version' "raised; index 'entries:' '  demo: [{version: ${bad}}]'"
done
row 1 'index.yaml' 'rm index.yaml'
row 1 'usage:' 'set --' # no arguments
row 1 'usage:' ':' index.yaml extra
mkdir "$tmp/empty"
run_path="$tmp/empty"
row 1 'ruby not found' ':'

if ((failures)); then
  echo "test-summarize-unpublished-charts: ${failures} failed"
  exit 1
fi
echo "test-summarize-unpublished-charts: all passed"
