#!/usr/bin/env bash
# Tests for scripts/report-scheduled-failure.sh, with a stub gh (needs jq).
# REPORTER=/path runs them against another copy.
# shellcheck disable=SC2016 # the stub body is literal, and each row's change is eval'd inside its fixture
set -euo pipefail

reporter="${REPORTER:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/report-scheduled-failure.sh}"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/report-scheduled-failure.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
failures=0

# The stub holds the repository's issues in issues.json and logs what changes them. Unlike GitHub, it
# ignores the creator filter of the list, so the script's own check of the author is what is tested.
mkdir "$tmp/bin"
cat >"$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail

refuse() {
  echo "gh: HTTP 500 ($1)" >&2
  exit 1
}
update() {
  jq "$@" issues.json >issues.new && mv issues.new issues.json
}

list='repos/o/r/issues?state=open&creator=github-actions%5Bbot%5D&per_page=100'
if [[ "$1 $2" == 'api --paginate' && $3 == "$list" && $# == 3 ]]; then
  [[ ${FAIL_GH:-} != list ]] || { echo '[]'; refuse list; }
  # two pages, as gh prints them
  jq '[.[] | select(.state == "open")] | .[:1]' issues.json
  jq '[.[] | select(.state == "open")] | .[1:]' issues.json
elif [[ "$*" == 'api repos/o/r/labels/automation --silent' ]]; then
  [[ -f label ]] || { echo '{"message":"Label does not exist"}'; refuse label; }
elif [[ "$1 $2 $3 $4" == 'api --method POST repos/o/r/issues' ]]; then
  [[ ${FAIL_GH:-} != create ]] || refuse create
  shift 4
  title='' body='' labels=''
  while [[ $1 == -f ]]; do
    case $2 in
      title=*) title="${2#title=}" ;;
      body=*) body="${2#body=}" ;;
      'labels[]='*) labels="${2#*=}" ;;
      *) refuse "field $2" ;;
    esac
    shift 2
  done
  [[ $* == --silent ]] || refuse "argument $*"
  printf 'create %s\n' "$labels" >>calls
  printf '%s\n' "$body" >body
  update --arg title "$title" --arg labels "$labels" \
    '. + [{number: 100, title: $title, state: "open", user: {login: "github-actions[bot]"}, labels: $labels}]'
elif [[ "$1 $2 $3" == 'api --method POST' && $4 == repos/o/r/issues/*/comments && $5 == -f && $6 == body=* &&
  $7 == --silent ]]; then
  [[ ${FAIL_GH:-} != comment ]] || refuse comment
  number="${4#repos/o/r/issues/}"
  printf 'comment %s %s\n' "${number%/comments}" "${6#body=}" >>calls
elif [[ "$1 $2 $3" == 'api --method PATCH' && $4 == repos/o/r/issues/* &&
  "${*:5}" == '-f state=closed -f state_reason=completed --silent' ]]; then
  [[ ${FAIL_GH:-} != close ]] || refuse close
  number="${4##*/}"
  printf 'close %s\n' "$number" >>calls
  update --argjson number "$number" 'map(if .number == $number then .state = "closed" else . end)'
else
  refuse "call $*"
fi
STUB
chmod +x "$tmp/bin/gh"

url=https://github.com/o/r/actions/runs/42
title='Weekly check failed'

# issue NUMBER TITLE [AUTHOR] [STATE]: add an issue to the repository
issue() {
  jq --argjson number "$1" --arg title "$2" --arg login "${3:-github-actions[bot]}" --arg state "${4:-open}" \
    '. + [{number: $number, title: $title, state: $state, user: {login: $login}}]' issues.json >issues.new
  mv issues.new issues.json
}

# row STATUS WANT_ERR WANT_CALLS CHANGE [ARG...]: apply CHANGE to a repository without issues or label, run
# with ARG (default: the title, the URL and fail), then expect STATUS, WANT_ERR in stderr and exactly
# WANT_CALLS among the calls that change something.
row() {
  local status="$1" want="$2" calls="$3" change="$4" err got=0 made
  shift 4
  (($#)) || set -- "$title" "$url" fail
  cd "$tmp"
  rm -rf work
  mkdir work
  cd work
  : >calls
  echo '[]' >issues.json
  local repo=o/r
  export FAIL_GH=''
  eval "$change"
  GITHUB_REPOSITORY="$repo" PATH="${run_path:-$tmp/bin:$PATH}" "$BASH" "$reporter" "$@" >/dev/null 2>"$tmp/err" || got=$?
  err="$(<"$tmp/err")"
  made="$(<calls)"
  if [[ $got != "$status" || $err != *"$want"* || $made != "$calls" ]]; then
    echo "FAIL ${change} $*: want ${status} '${want}' calls '${calls}'; got ${got}: stderr '${err}' calls '${made}'"
    failures=$((failures + 1))
  fi
}

# check WHAT EXPRESSION: eval EXPRESSION in the last row's repository
check() {
  if ! eval "$2"; then
    echo "FAIL $1: $2"
    failures=$((failures + 1))
  fi
}

nl=$'\n'
again="The check failed again: $url"
passed="The check passed again: $url"
closed="comment 7 $passed${nl}close 7"

row 0 '' 'create ' ':'
check 'the body is fixed text and the run link' '[[ $(<body) == "A scheduled check failed. The log of the run says what it found: $url

This issue is closed by the next run in which the check passes." ]]'
check 'the title is the given one' '[[ $(jq -r ".[0].title" issues.json) == "$title" ]]'
row 0 '' 'create automation' ': >label'
row 0 '' 'create ' ':' "$title" "$url" failure
row 0 '' 'create ' ':' "$title" "$url/attempts/2" fail
row 0 '' "comment 7 $again" 'issue 7 "$title"'
# the oldest of two, wherever the list has it
row 0 '' "comment 3 $again" 'issue 7 "$title"; issue 3 "$title"'
row 0 '' "comment 7 $again" 'issue 5 "Another title"; issue 7 "$title"'
# a second failure comments on the issue the first one opened
row 0 '' "create ${nl}comment 100 $again" 'GITHUB_REPOSITORY=o/r PATH="$tmp/bin:$PATH" "$BASH" "$reporter" "$title" "$url" fail >/dev/null'

# issues it must not take for its own: a stranger's, another title, a closed one, a pull request
for other in 'issue 7 "$title" stranger' 'issue 7 "$title" github-actions' 'issue 7 "$title again"' \
  'issue 7 "weekly check failed"' 'issue 7 "Weekly check"' 'issue 7 "$title" "github-actions[bot]" closed' \
  'issue 7 "$title"; jq ".[0].pull_request = {}" issues.json >n; mv n issues.json'; do
  row 0 '' 'create ' "$other"
  row 0 '' '' "$other" "$title" "$url" pass
done

row 0 '' "$closed" 'issue 7 "$title"' "$title" "$url" pass
check 'the issue is closed' '[[ $(jq -r ".[0].state" issues.json) == closed ]]'
row 0 '' "$closed" 'issue 7 "$title"' "$title" "$url" success
row 0 '' "$closed${nl}comment 9 $passed${nl}close 9" 'issue 7 "$title"; issue 8 "$title" stranger; issue 9 "$title"' \
  "$title" "$url" pass
row 0 '' '' ':' "$title" "$url" pass

# a check that gave no answer is not a pass
for result in cancelled skipped; do
  row 0 '' '' 'issue 7 "$title"' "$title" "$url" "$result"
  check "$result leaves the issue open" '[[ $(jq -r ".[0].state" issues.json) == open ]]'
  row 0 '' '' ':' "$title" "$url" "$result"
done
for result in '' Pass passed neutral 'pass ' timed_out; do
  row 1 'usage:' '' 'issue 7 "$title"' "$title" "$url" "$result"
done

# gh failing: nothing is changed on a list that cannot be read, and each later failure fails the run
row 1 'cannot list the open issues' '' 'FAIL_GH=list'
row 1 'cannot list the open issues' '' 'issue 7 "$title"; FAIL_GH=list' "$title" "$url" pass
row 1 'HTTP 500' '' 'FAIL_GH=create'
row 1 'HTTP 500' '' 'issue 7 "$title"; FAIL_GH=comment'
row 1 'HTTP 500' '' 'issue 7 "$title"; FAIL_GH=comment' "$title" "$url" pass
row 1 'HTTP 500' "comment 7 $passed" 'issue 7 "$title"; FAIL_GH=close' "$title" "$url" pass

row 1 'usage:' '' ':' "$title" "$url"
row 1 'usage:' '' ':' "$title" "$url" fail extra
row 1 'the title must be one line' '' ':' '' "$url" fail
row 1 'the title must be one line' '' ':' "a${nl}b" "$url" fail
for bad in '' 'http://github.com/o/r/actions/runs/42' "$url x" "$url${nl}more text" "see $url" \
  'https://example.com/o/r/actions/runs/42' 'https://github.com/o/r/issues/42'; do
  row 1 'not the URL of a workflow run' '' ':' "$title" "$bad" fail
done
row 1 'GITHUB_REPOSITORY is not set' '' 'repo='
mkdir "$tmp/empty"
run_path="$tmp/empty"
row 1 'gh not found' '' ':'

if ((failures)); then
  echo "test-report-scheduled-failure: ${failures} failed"
  exit 1
fi
echo "test-report-scheduled-failure: all passed"
