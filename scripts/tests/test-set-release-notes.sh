#!/usr/bin/env bash
# Tests for scripts/set-release-notes.sh, with a stub gh. SETTER=/path runs them against another copy,
# which needs check-release-notes.sh beside it.
# shellcheck disable=SC2016 # the stub body is literal, and each row's change is eval'd inside its fixture
set -euo pipefail

setter="${SETTER:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/set-release-notes.sh}"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/set-release-notes.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
failures=0

# The stub logs each call. releases/<tag> is the body of a release; without the file there is no release.
mkdir "$tmp/bin"
cat >"$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
# api repos/R/releases/tags/TAG --jq .id: a published release only, here with the id id-TAG
# api --method PATCH repos/R/releases/ID -F body=@FILE --silent
set -euo pipefail
printf 'gh %s\n' "$*" >>calls
if [[ $1 == api && $2 == repos/o/r/releases/tags/* && "$3 $4" == '--jq .id' ]]; then
  tag="${2##*/}"
  tag="${tag//%2B/+}"
  if [[ ! -f releases/$tag ]]; then
    echo '{"message":"Not Found","status":"404"}' # gh prints the body too
    echo 'gh: Not Found (HTTP 404)' >&2
    exit 1
  fi
  echo "id-$tag"
elif [[ -z ${FAIL_EDIT:-} && "$1 $2 $3" == 'api --method PATCH' && $4 == repos/o/r/releases/id-* &&
  $5 == -F && $6 == body=@* && $7 == --silent ]]; then
  cat "${6#body=@}" >"releases/${4#repos/o/r/releases/id-}"
else
  echo 'gh: HTTP 500' >&2
  exit 1
fi
STUB
chmod +x "$tmp/bin/gh"

# chart NAME VERSION: a chart with its release and its notes
chart() {
  mkdir -p "charts/$1"
  printf 'name: %s\nversion: %s\n' "$1" "$2" >"charts/$1/Chart.yaml"
  printf '## %s %s\n' "$1" "$2" >"docs/releases/$1-$2.md"
  echo 'the chart description' >"releases/$1-$2"
}
find_id() { printf 'gh api repos/o/r/releases/tags/%s --jq .id' "${1//+/%2B}"; }
edit() { # TAG [NOTES]: the calls that set its notes
  printf '%s\ngh api --method PATCH repos/o/r/releases/id-%s -F body=@%s/%s.md --silent' \
    "$(find_id "$1")" "$1" "${2:-docs/releases}" "$1"
}
body() { cat "releases/$1" 2>/dev/null || true; }

# row STATUS WANT_ERR WANT_CALLS CHECK CHANGE [ARG...]: apply CHANGE to a tree with the charts demo and
# other, run with ARG, then expect STATUS, WANT_ERR in stderr, exactly WANT_CALLS and CHECK to hold.
row() {
  local status="$1" want="$2" calls="$3" check="$4" change="$5" err got=0 made
  shift 5
  cd "$tmp"
  rm -rf work
  mkdir -p work/docs/releases work/releases
  cd work
  : >calls
  chart demo 0.1.0
  chart other 1.0.0+b.1
  local repo=o/r
  eval "$change"
  GITHUB_REPOSITORY="$repo" PATH="${run_path:-$tmp/bin:$PATH}" "$BASH" "$setter" "$@" >/dev/null 2>"$tmp/err" || got=$?
  err="$(<"$tmp/err")"
  made="$(<calls)"
  if [[ $got != "$status" || $err != *"$want"* || $made != "$calls" ]] || ! eval "$check"; then
    echo "FAIL ${change} $*: want ${status} '${want}' calls '${calls}' and ${check}; got ${got}: stderr '${err}' calls '${made}'"
    failures=$((failures + 1))
  fi
}

nl=$'\n'
both="$(edit demo-0.1.0)${nl}$(edit other-1.0.0+b.1)"
set_both='[[ $(body demo-0.1.0) == "## demo 0.1.0" && $(body other-1.0.0+b.1) == "## other 1.0.0+b.1" ]]'
untouched='[[ $(body demo-0.1.0) == "the chart description" ]]'
other_set='[[ $(body other-1.0.0+b.1) == "## other 1.0.0+b.1" ]]'

row 0 '' "$both" "$set_both" ':'
# a second run changes nothing and succeeds
row 0 '' "$both${nl}$both" "$set_both" 'GITHUB_REPOSITORY=o/r PATH="$tmp/bin:$PATH" "$BASH" "$setter" >/dev/null 2>&1 || true'
row 0 '' "$(edit demo-0.1.0 n)${nl}$(edit other-1.0.0+b.1 n)" "$set_both" 'mv charts c; mv docs/releases n' c n

row 1 'cannot set the notes of the release demo-0.1.0' "$(find_id demo-0.1.0)${nl}$(edit other-1.0.0+b.1)" "$other_set && [[ ! -e releases/demo-0.1.0 ]]" \
  'rm releases/demo-0.1.0'
row 1 'cannot set the notes of the release other-1.0.0+b.1' "$(edit demo-0.1.0)${nl}$(find_id other-1.0.0+b.1)" '[[ $(body demo-0.1.0) == "## demo 0.1.0" ]]' \
  'rm releases/other-1.0.0+b.1'
row 1 'cannot set the notes of the release other-1.0.0+b.1' "$both" "$untouched" 'export FAIL_EDIT=1'
unset FAIL_EDIT
row 1 'no release was edited' '' "$untouched" 'rm docs/releases/other-1.0.0+b.1.md'
row 1 'no release was edited' '' "$untouched" ': >docs/releases/demo-0.1.0.md'
row 1 'GITHUB_REPOSITORY is not set' '' "$untouched" 'repo='
row 1 'usage:' '' "$untouched" ':' charts docs/releases extra
mkdir "$tmp/empty"
run_path="$tmp/empty"
row 1 'gh not found' '' ':' ':'

if ((failures)); then
  echo "test-set-release-notes: ${failures} failed"
  exit 1
fi
echo "test-set-release-notes: all passed"
