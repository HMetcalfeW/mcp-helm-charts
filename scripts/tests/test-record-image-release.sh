#!/usr/bin/env bash
# Tests for scripts/record-image-release.sh, with a stub gh, and for the step of the Chart image updates
# workflow that runs it for every image (needs jq and ruby). No network.
# RECORDER=/path runs them against another copy.
# shellcheck disable=SC2016 # the stub body is literal, and each row's setup is eval'd inside its fixture
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
recorder="${RECORDER:-$root/scripts/record-image-release.sh}"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/test-record-image-release.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
failures=0

# The stub holds the issues in issues.json and each issue's comments in comments-<n>.json, and logs what
# changes them. A list comes in two pages, and only the first without --paginate. Unlike GitHub it ignores
# the creator filter, so the script's own check of the author is what is tested.
mkdir "$tmp/bin"
cat >"$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail

refuse() {
  echo "gh: HTTP 500 ($1)" >&2
  exit 1
}
pages() { # FILE FILTER PAGINATE
  jq "[$2] | .[:1]" "$1"
  [[ -z $3 ]] || jq "[$2] | .[1:]" "$1"
}

[[ $1 == api ]] || refuse "call $*"
shift
paginate='' method=GET path='' jqf='' silent=''
fields=()
while (($#)); do
  case $1 in
    --paginate) paginate=1 ;;
    --method) method=$2; shift ;;
    --jq) jqf=$2; shift ;;
    --silent) silent=1 ;;
    -f) fields+=("$2"); shift ;;
    repos/o/r/*) path="${1#repos/o/r/}" ;;
    *) refuse "argument $1" ;;
  esac
  shift
done
field() { # NAME
  local each
  for each in ${fields[@]+"${fields[@]}"}; do
    [[ $each != "$1="* ]] || printf '%s' "${each#*=}"
  done
}

case "$method $path" in
  'GET issues?state=open&creator=github-actions%5Bbot%5D&per_page=100')
    [[ ${FAIL_GH:-} != list ]] || refuse list
    pages issues.json '.[] | select(.state == "open")' "$paginate"
    ;;
  'GET issues/'*'/comments?per_page=100')
    [[ ${FAIL_GH:-} != comments ]] || { echo '[]'; refuse comments; }
    number="${path#issues/}"
    number="${number%%/*}"
    [[ -f comments-$number.json ]] || echo '[]' >"comments-$number.json"
    pages "comments-$number.json" '.[]' "$paginate"
    ;;
  'GET labels/'*) [[ -f label-${path#labels/} ]] || refuse label ;;
  'POST issues')
    [[ ${FAIL_GH:-} != create && $jqf == .number ]] || refuse create
    printf 'create %s\n' "$(field 'labels[]')" >>calls
    field body >>bodies
    jq --arg title "$(field title)" \
      '. + [{number: 100, title: $title, state: "open", user: {login: "github-actions[bot]"}}]' issues.json >new
    mv new issues.json
    echo "${NUMBER:-100}"
    ;;
  'POST issues/'*'/comments')
    [[ ${FAIL_GH:-} != comment && -n $silent ]] || refuse comment
    number="${path#issues/}"
    number="${number%/comments}"
    body="$(field body)"
    printf 'comment %s %s\n' "$number" "${body%%$'\n'*}" >>calls
    printf '%s\n--\n' "$body" >>bodies
    # a later run reads it
    [[ -f comments-$number.json ]] || echo '[]' >"comments-$number.json"
    jq --arg body "$body" '. + [{id: (length + 1), body: $body, user: {login: "github-actions[bot]"},
      created_at: "2027-01-15T08:00:00Z", updated_at: "2027-01-15T08:00:00Z"}]' "comments-$number.json" >new
    mv new "comments-$number.json"
    ;;
  'POST issues/'*'/labels')
    [[ ${FAIL_GH:-} != label ]] || refuse label
    number="${path#issues/}"
    printf 'label %s %s\n' "${number%/labels}" "$(field 'labels[]')" >>calls
    ;;
  'PATCH issues/'*)
    [[ ${FAIL_GH:-} != close && $(field state) == closed && $(field state_reason) == completed ]] || refuse close
    printf 'close %s\n' "${path#issues/}" >>calls
    ;;
  *) refuse "call $method $path" ;;
esac
STUB
chmod +x "$tmp/bin/gh"

now=1800000000
day=86400
week=604800
repository=ghcr.io/o/i
title="Image updates: $repository"
sha() { printf 'sha256:'; printf "%064d" 0 | tr 0 "$1"; }
a="$(sha a)" b="$(sha b)" c="$(sha c)"

# issue NUMBER [TITLE] [AUTHOR] [STATE]
issue() {
  jq --argjson number "$1" --arg title "${2:-$title}" --arg login "${3:-github-actions[bot]}" \
    --arg state "${4:-open}" '. + [{number: $number, title: $title, state: $state, user: {login: $login}}]' \
    issues.json >new
  mv new issues.json
}
# note NUMBER AGE BODY [AUTHOR] [EDITED]: a comment written AGE seconds ago, edited a second later if EDITED
note() {
  local file="comments-$1.json"
  [[ -f $file ]] || echo '[]' >"$file"
  jq --argjson at "$((now - $2))" --arg body "$3" --arg login "${4:-github-actions[bot]}" \
    --argjson edited "$([[ -n ${5:-} ]] && echo 1 || echo 0)" \
    '. + [{id: (length + 1), body: $body, user: {login: $login}, created_at: ($at | todate),
      updated_at: ($at + $edited | todate)}]' "$file" >new
  mv new "$file"
}
# seen AGE TAG DIGEST [AUTHOR] [EDITED]: a sighting on issue 7
seen() { note 7 "$1" "Seen: \`$2\` \`$3\`"$'\n\ntext' "${4:-}" "${5:-}"; }

# row STATUS WANT_ERR WANT_OUT WANT_CALLS SETUP INPUT [ARG...]: run SETUP in a repository without issues or
# labels, then the script with INPUT on stdin and ARG (default: the repository, v1.2.0 and now); expect
# STATUS, WANT_ERR in stderr, exactly WANT_OUT on stdout and exactly WANT_CALLS that change something.
row() {
  local status="$1" want="$2" out="$3" calls="$4" setup="$5" input="$6" got=0 made err did
  shift 6
  (($#)) || set -- "$repository" v1.2.0 "$now"
  cd "$tmp"
  rm -rf work
  mkdir work
  cd work
  : >calls
  : >bodies
  echo '[]' >issues.json
  export FAIL_GH='' NUMBER=''
  local github=o/r
  eval "$setup"
  made="$(printf '%s' "$input" | GITHUB_REPOSITORY="$github" PATH="$tmp/bin:$PATH" "$BASH" "$recorder" "$@" \
    2>"$tmp/err")" || got=$?
  err="$(<"$tmp/err")"
  did="$(<calls)"
  if [[ $got != "$status" || $err != *"$want"* || $made != "$out" || $did != "$calls" ]]; then
    echo "FAIL ${setup} <<<'${input}' $*: want ${status} '${want}' out '${out}' calls '${calls}';" \
      "got ${got}: stderr '${err}' out '${made}' calls '${did}'"
    failures=$((failures + 1))
  fi
}
check() {
  if ! eval "$2"; then
    echo "FAIL $1: $2"
    failures=$((failures + 1))
  fi
}

nl=$'\n'
one="v1.3.0 $a"
first="comment 100 Seen: \`v1.3.0\` \`$a\`"
again="comment 7 Seen: \`v1.3.0\` \`$a\`"
ready="ready v1.3.0 $a"

# nothing newer and no issue: nothing happens
row 0 '' '' '' ':' ''
row 0 '' '' '' ':' "$nl"
# a first sighting opens the issue and is never ready
row 0 '' '' "create ${nl}$first" ':' "$one"
check 'the issue body' '[[ $(<bodies) == "Releases of \`ghcr.io/o/i\` that are newer than the tag the charts pin are recorded here, one comment for each tag and digest.

A release of the pinned major is proposed once it has been recorded for 7 days with the same digest. A new major is only recorded.

Only comments that this workflow wrote and nobody edited count. This issue is closed when no release is newer than the pin.

https://ghcr.io/o/iSeen: \`v1.3.0\` \`$a\`

Newer than the pinned \`v1.2.0\`. Its 7-day wait starts now.

https://ghcr.io/o/i
--" ]]'
check 'a first sighting names no earlier digest' '! grep -q "must not be merged" bodies'
check 'the title' '[[ $(jq -r ".[0].title" issues.json) == "$title" ]]'
# labels are added only if they exist
row 0 '' '' "create automation${nl}$first" ': >label-automation; : >label-needs-maintainer' "$one"

# the wait: 6 days 23 hours is not enough, 7 days are
have='issue 7; seen'
row 0 '' '' '' "$have $((week - 3600)) v1.3.0 $a" "$one"
row 0 '' '' '' "$have $((week - 1)) v1.3.0 $a" "$one"
row 0 '' "$ready" '' "$have $week v1.3.0 $a" "$one"
row 0 '' "$ready" '' "$have $((30 * day)) v1.3.0 $a" "$one"
row 0 '' '' '' "$have 0 v1.3.0 $a" "$one"
# the oldest of two sightings of the same digest starts the wait
row 0 '' "$ready" '' "$have $week v1.3.0 $a; seen $day v1.3.0 $a" "$one"

# a moved tag is recorded and waits again
moved="$have $((30 * day)) v1.3.0 $b"
row 0 '' '' "$again" "$moved" "$one"
check 'it says it moved' 'grep -qF "The tag moved: it was last recorded as \`$b\`. An update branch made for the earlier digest must not be merged: delete it, or keep it to skip the version. Its 7-day wait starts again." bodies'
row 0 '' '' '' "$moved; seen $day v1.3.0 $a" "$one"
row 0 '' "$ready" '' "$moved; seen $week v1.3.0 $a" "$one"
# comments that come out of order are read by their time: the last one written says what the tag holds
row 0 '' '' "$again" "$have $day v1.3.0 $b; seen $week v1.3.0 $a" "$one"
row 0 '' "$ready" '' "$have $week v1.3.0 $a; seen $((30 * day)) v1.3.0 $b" "$one"
# and the first of the sightings of one digest starts its wait
row 0 '' "$ready" '' "$have $day v1.3.0 $a; seen $week v1.3.0 $a" "$one"
# also when it moves back to a digest it had before
row 0 '' '' "$again" "$have $((30 * day)) v1.3.0 $a; seen $((10 * day)) v1.3.0 $b" "$one"

# what does not count: a stranger's comment, an edited one, one that only mentions a sighting
for other in "seen $week v1.3.0 $a stranger" "seen $week v1.3.0 $a github-actions" \
  "seen $week v1.3.0 $a 'github-actions[bot]' edited" "note 7 $week \"see Seen: \\\`v1.3.0\\\` \\\`$a\\\`\"" \
  "note 7 $week \"\$(printf 'quote\\nSeen: \`v1.3.0\` \`%s\`' $a)\"" "note 7 $week 'Seen: v1.3.0 $a'"; do
  row 0 '' '' "$again" "issue 7; $other" "$one"
done
# nor does a stranger's comment or an edited one move a tag
row 0 '' "$ready" '' "$have $week v1.3.0 $a; seen $day v1.3.0 $b stranger" "$one"
row 0 '' "$ready" '' "$have $week v1.3.0 $a; seen $day v1.3.0 $b 'github-actions[bot]' edited" "$one"

# issues it must not take for its own: a stranger's, another title, a closed one, a pull request
for other in "issue 7 '$title' stranger" "issue 7 '$title' github-actions" "issue 7 '$title again'" \
  "issue 7 'Image updates: ghcr.io/o'" "issue 7 '$title' 'github-actions[bot]' closed" \
  "issue 7; jq '.[0].pull_request = {}' issues.json >n; mv n issues.json"; do
  row 0 '' '' "create ${nl}$first" "$other; seen $week v1.3.0 $a" "$one"
  row 0 '' '' '' "$other" ''
done

# the second page of issues and of comments is read
row 0 '' "$ready" '' "issue 5 'Another title'; issue 7; seen $week v1.3.0 $a" "$one"
row 0 '' "$ready" '' "issue 7; note 7 $((30 * day)) hello; seen $week v1.3.0 $a" "$one"
row 0 '' '' '' "issue 7; note 7 $((30 * day)) hello; seen $day v1.3.0 $a" "$one"
# the oldest of two issues
row 0 '' "$ready" '' "issue 9; issue 7; seen $week v1.3.0 $a" "$one"

# a newer version seen yesterday next to one seen 8 days ago: the older one is ready
two="v1.3.0 $a${nl}v1.4.0 $b"
row 0 '' "$ready" '' "$have $((8 * day)) v1.3.0 $a; seen $day v1.4.0 $b" "$two"
# of two that are ready, the newest by number, whatever the order of the lines
row 0 '' "ready v1.10.0 $b" '' "$have $week v1.9.0 $a; seen $week v1.10.0 $b" "v1.10.0 $b${nl}v1.9.0 $a"
# only what is still listed can be ready
row 0 '' '' "comment 7 Seen: \`v1.5.0\` \`$c\`" "$have $week v1.4.0 $b" "v1.5.0 $c"
# several new ones are recorded, oldest first
row 0 '' '' "create ${nl}$first${nl}comment 100 Seen: \`v1.4.0\` \`$b\`" ':' "v1.4.0 $b${nl}$one"

# a new major is recorded for the maintainer and is never ready
major="comment 7 Seen: \`v2.0.0\` \`$c\`"
row 0 '' '' "$major" 'issue 7' "v2.0.0 $c"
check 'it needs the maintainer' 'grep -qF "This is a new major (the charts pin \`v1.2.0\`). It is not applied automatically: it needs the maintainer." bodies'
row 0 '' '' "label 7 needs-maintainer${nl}$major" 'issue 7; : >label-needs-maintainer' "v2.0.0 $c"
row 0 '' '' '' "$have $((30 * day)) v2.0.0 $c" "v2.0.0 $c"
row 0 '' "$ready" '' "$have $((30 * day)) v2.0.0 $c; seen $week v1.3.0 $a" "$one${nl}v2.0.0 $c"

# nothing newer than the pin closes the open issue, and every duplicate of it, but no one else's
row 0 '' '' "comment 7 No release is newer than the pinned \`v1.2.0\`.${nl}close 7" 'issue 7' ''
row 0 '' '' "comment 7 No release is newer than the pinned \`v1.2.0\`.${nl}close 7" \
  "issue 7; issue 8 '$title' stranger" ''
closed="comment 7 No release is newer than the pinned \`v1.2.0\`.${nl}close 7"
closed+="${nl}comment 9 No release is newer than the pinned \`v1.2.0\`.${nl}close 9"
row 0 '' '' "$closed" 'issue 9; issue 7' ''

# other registries, other shapes
row 0 '' '' "create ${nl}comment 100 Seen: \`4.6.0-uvx\` \`$a\`" ':' "4.6.0-uvx $a" o/i 4.5.0-uvx "$now"
check 'the Docker Hub link' 'grep -qx "https://hub.docker.com/r/o/i/tags" bodies'
row 0 '' '' "create ${nl}comment 100 Seen: \`1.3.0\` \`$a\`" ':' "1.3.0 $a" us-central1-docker.pkg.dev/p/r/i 1.2.0 "$now"
check 'the Artifact Registry link' \
  'grep -qx "https://console.cloud.google.com/artifacts/docker/p/us-central1/r/i" bodies'

# A dated pin: a release is a higher version of any date, compared by its numbers
dated=("$repository" 3.6.0-2026-12-28 "$now")
new_date=3.7.0-2027-01-02
row 0 '' '' "create ${nl}comment 100 Seen: \`$new_date\` \`$a\`" ':' "$new_date $a" "${dated[@]}"
row 0 '' "ready $new_date $a" '' "$have $week $new_date $a" "$new_date $a" "${dated[@]}"
row 0 '' '' '' "$have $((week - 1)) $new_date $a" "$new_date $a" "${dated[@]}"
# an earlier date than the pin's, of a higher version
row 0 '' '' "create ${nl}comment 100 Seen: \`3.6.1-2026-01-31\` \`$a\`" ':' "3.6.1-2026-01-31 $a" "${dated[@]}"
row 0 '' "ready 3.10.0-2027-01-01 $b" '' "$have $week 3.9.0-2027-03-01 $a; seen $week 3.10.0-2027-01-01 $b" \
  "3.10.0-2027-01-01 $b${nl}3.9.0-2027-03-01 $a" "${dated[@]}"
row 0 '' '' "label 7 needs-maintainer${nl}comment 7 Seen: \`4.0.0-2027-01-02\` \`$a\`" \
  'issue 7; : >label-needs-maintainer' "4.0.0-2027-01-02 $a" "${dated[@]}"
# the pinned version of any date, a lower one, two dates of one version and other shapes change nothing
for bad in "3.6.0-2026-12-28 $a" "3.6.0-2026-12-29 $a" "3.6.0-2027-01-01 $a" "3.5.0-2027-01-01 $a" \
  "3.7.0 $a" "v$new_date $a" "3.7.0-2027-13-01 $a" "3.7.0-2027-00-01 $a" "3.7.0-2027-01-00 $a" \
  "3.7.0-2027-01-32 $a" "3.7.0-20270102 $a" "$new_date-r1 $a" "3.7.0-uvx $a"; do
  row 1 'record-image-release:' '' '' 'issue 7' "$bad" "${dated[@]}"
done
row 1 '3.7.0 is listed twice' '' '' 'issue 7' "$new_date $a${nl}3.7.0-2027-01-03 $b" "${dated[@]}"
row 1 '3.7.0 is listed twice' '' '' 'issue 7' "3.7.0-2027-01-03 $a${nl}3.8.0-2027-01-03 $a${nl}$new_date $a" "${dated[@]}"
row 1 '3.7.0 is listed twice' '' '' 'issue 7' "$new_date $a${nl}$new_date $a" "${dated[@]}"
# a pin without a date takes no dated line
for tag in v1.2.0 4.5.0-uvx; do
  row 1 "a release like $tag" '' '' 'issue 7' "v1.3.0-2026-12-28 $a" "$repository" "$tag" "$now"
done
for tag in 3.6.0-2026-13-01 3.6.0-2026-00-01 3.6.0-2026-01-32 3.6.0-20261228 3.6.0-2026-12-28-r1 3.6.0-r0 \
  3.6.0-r01 3.6.0-rc1; do
  row 1 'the pinned tag is not [v]X.Y.Z, [v]X.Y.Z-<letters>, [v]X.Y.Z-r<N> or' '' '' 'issue 7' "$new_date $a" \
    "$repository" "$tag" "$now"
done

# A rebuilt pin: a release is a higher X.Y.Z of any N, or a higher N of the pinned X.Y.Z
rebuilt=("$repository" 0.25.2-r1 "$now")
# a rebuild of the pinned version is recorded and, after the same 7 days, ready
row 0 '' '' "create ${nl}comment 100 Seen: \`0.25.2-r2\` \`$a\`" ':' "0.25.2-r2 $a" "${rebuilt[@]}"
check 'it names the pin' 'grep -qF "Newer than the pinned \`0.25.2-r1\`." bodies'
row 0 '' '' '' "$have $((week - 1)) 0.25.2-r2 $a" "0.25.2-r2 $a" "${rebuilt[@]}"
row 0 '' "ready 0.25.2-r2 $a" '' "$have $week 0.25.2-r2 $a" "0.25.2-r2 $a" "${rebuilt[@]}"
row 0 '' "ready 0.25.2-r10 $b" '' "$have $week 0.25.2-r10 $b" "0.25.2-r10 $b" "$repository" 0.25.2-r9 "$now"
# a rebuild and a new version: both recorded, oldest first, and the newest that has waited is ready
row 0 '' '' "create ${nl}comment 100 Seen: \`0.25.2-r2\` \`$a\`${nl}comment 100 Seen: \`0.25.3-r1\` \`$b\`" ':' \
  "0.25.3-r1 $b${nl}0.25.2-r2 $a" "${rebuilt[@]}"
row 0 '' "ready 0.25.3-r1 $b" '' "$have $week 0.25.2-r2 $a; seen $week 0.25.3-r1 $b" \
  "0.25.2-r2 $a${nl}0.25.3-r1 $b" "${rebuilt[@]}"
# a new rebuild starts its own wait
row 0 '' '' "comment 7 Seen: \`0.25.3-r2\` \`$b\`" "$have $week 0.25.3-r1 $a" "0.25.3-r2 $b" "${rebuilt[@]}"
# a new major is only recorded
row 0 '' '' "comment 7 Seen: \`1.0.0-r1\` \`$a\`" 'issue 7' "1.0.0-r1 $a" "${rebuilt[@]}"
check 'it needs the maintainer' 'grep -qF "This is a new major (the charts pin \`0.25.2-r1\`)." bodies'
# one line for each X.Y.Z
row 1 '0.25.3 is listed twice' '' '' 'issue 7' "0.25.3-r1 $a${nl}0.25.3-r2 $b" "${rebuilt[@]}"
row 1 '0.25.2 is listed twice' '' '' 'issue 7' "0.25.2-r2 $a${nl}0.25.2-r3 $b" "${rebuilt[@]}"
# the pinned rebuild, a lower one, a lower version and every other shape are no release of a rebuilt pin
for bad in "0.25.2-r1 $a" "0.25.1-r9 $a" "0.25.3 $a" "0.25.3-r0 $a" "0.25.3-r01 $a" "0.25.3-rc1 $a" \
  "0.25.3-r $a" "v0.25.3-r1 $a" "0.25.3-uvx $a" "0.25.3-2027-01-02 $a" "0.25.3-r1-uvx $a"; do
  row 1 'record-image-release:' '' '' 'issue 7' "$bad" "${rebuilt[@]}"
done
row 1 'is not newer' '' '' 'issue 7' "0.25.2-r9 $a" "$repository" 0.25.2-r10 "$now"
# and a rebuild is no release of a pin of another shape
for tag in 0.25.2 4.5.0-uvx 3.6.0-2026-12-28; do
  row 1 "a release like $tag" '' '' 'issue 7' "5.0.0-r1 $a" "$repository" "$tag" "$now"
done

# a line that is not a newer release of the pin's shape changes nothing
for bad in "v1.2.0 $a" "v1.1.0 $a" "v0.9.0 $a" "1.3.0 $a" "v1.3.0-rc.1 $a" "v1.3.0 sha256:abc" "v1.3.0" \
  "v1.3.0 $a extra" "v01.3.0 $a" '-' "v1.3.0 $(sha A)" "v1.3.0 $a${nl}v1.3.0 $b" "v1.3.0 $a${nl}<script>"; do
  row 1 'record-image-release:' '' '' 'issue 7' "$bad"
done
for args in 'o/i v1.2.0' 'o/i v1.2 1800000000' 'o/i latest 1800000000' 'O/i v1.2.0 1800000000' \
  'o/i?x v1.2.0 1800000000' 'o/i v1.2.0 now' 'o/i v1.2.0 0' 'o/i v1.2.0 1800000000 extra'; do
  # shellcheck disable=SC2086 # the words are the arguments
  row 1 'record-image-release:' '' '' 'issue 7' "$one" $args
done
row 1 'GITHUB_REPOSITORY is not set' '' '' 'github=' "$one"

# gh failing fails the run, and nothing is decided on a list that cannot be read
row 1 'cannot list the open issues' '' '' "$have $week v1.3.0 $a; FAIL_GH=list" "$one"
row 1 'cannot list the open issues' '' '' 'issue 7; FAIL_GH=list' ''
row 1 'cannot read the comments' '' '' "$have $week v1.3.0 $a; FAIL_GH=comments" "$one"
row 1 'cannot open the issue' '' '' 'FAIL_GH=create' "$one"
row 1 'did not name the issue' '' 'create ' 'NUMBER=x' "$one"
row 1 'HTTP 500' '' '' 'issue 7; FAIL_GH=comment' "$one"
row 1 'HTTP 500' '' '' "$have $week v1.3.0 $a; FAIL_GH=comment" "$two"
row 1 'HTTP 500' '' '' 'issue 7; : >label-needs-maintainer; FAIL_GH=label' "v2.0.0 $c"
row 1 'HTTP 500' '' "comment 7 No release is newer than the pinned \`v1.2.0\`." 'issue 7; FAIL_GH=close' ''

# an offered tag that the listing no longer holds was withdrawn
# offer TAG DIGEST [BRANCH] [AUTHOR] [EDITED]: the comment that offered it, on issue 7
offer() {
  note 7 "$day" "Prepared: \`$1\` \`$2\` on \`${3:-update/i-${1#v}}\`"$'\n\ntext' "${4:-}" "${5:-}"
}
# gone TAG DIGEST [BRANCH]: the first line, which is all, of the comment that says so
gone() {
  printf '%s' "Withdrawn: the registry no longer lists \`$1\`, which was offered with the digest \`$2\` on" \
    " the branch \`${3:-update/i-${1#v}}\`. Do not merge that branch: delete it."
}
# ran INPUT: a run before the one the row checks
ran() {
  printf '%s' "$1" | GITHUB_REPOSITORY=o/r PATH="$tmp/bin:$PATH" "$BASH" "$recorder" "$repository" v1.2.0 "$now" \
    >/dev/null 2>&1
  : >calls
  : >bodies
}
none="No release is newer than the pinned \`v1.2.0\`."
withdrawn="comment 7 $(gone v1.4.0 "$b")"
offered='issue 7; offer v1.4.0 $b'
# with something newer left, which is still recorded and ready
row 0 'v1.4.0 was withdrawn' "$ready" "$withdrawn" "$offered; seen $week v1.3.0 $a" "$one"
check 'the whole comment' '[[ $(<bodies) == "$(gone v1.4.0 "$b")$nl--" ]]'
# a chart name holds hyphens
row 0 '' "$ready" "comment 7 $(gone v1.4.0 "$b" update/a-mcp-1.4.0)" \
  "issue 7; offer v1.4.0 \$b update/a-mcp-1.4.0; seen $week v1.3.0 $a" "$one"
row 0 '' '' "$withdrawn${nl}$again" "$offered" "$one"
# with nothing newer left: said before the issue is closed
row 0 '' '' "$withdrawn${nl}comment 7 $none${nl}close 7" "$offered" ''
# once: a later run says nothing, with something newer left or not
row 0 '' "$ready" '' "$offered; seen $week v1.3.0 $a; ran '$one'" "$one"
row 0 '' '' "comment 7 $none${nl}close 7" "$offered; ran ''" ''
row 0 '' "$ready" '' "$offered; seen $week v1.3.0 $a; note 7 0 \"\$(gone v1.4.0 $b)\"" "$one"
# a copy by a stranger or an edited comment is not the bot saying it
for other in "stranger" "'github-actions[bot]' edited"; do
  row 0 '' "$ready" "$withdrawn" "$offered; seen $week v1.3.0 $a; note 7 0 \"\$(gone v1.4.0 $b)\" $other" "$one"
done
# two offers of one text are one comment; another digest or tag is another text
row 0 '' "$ready" "$withdrawn" "$offered; offer v1.4.0 \$b; seen $week v1.3.0 $a" "$one"
row 0 '' "$ready" '' "$offered; seen $week v1.3.0 $a; ran '$one'; offer v1.4.0 \$b" "$one"
row 0 '' "$ready" "comment 7 $(gone v1.4.0 "$c")" "$offered; seen $week v1.3.0 $a; ran '$one'; offer v1.4.0 \$c" "$one"
row 0 '' "$ready" "$withdrawn${nl}comment 7 $(gone v1.5.0 "$c")" \
  "$offered; offer v1.5.0 \$c; seen $week v1.3.0 $a" "$one"
# on the second page of comments too, and on each issue that is closed
row 0 '' "$ready" "$withdrawn" "issue 7; seen $week v1.3.0 $a; offer v1.4.0 \$b" "$one"
both="$withdrawn${nl}comment 7 $none${nl}close 7${nl}comment 9 $(gone v1.5.0 "$c")${nl}comment 9 $none${nl}close 9"
row 0 '' '' "$both" "issue 9; $offered; note 9 0 \"Prepared: \\\`v1.5.0\\\` \\\`$c\\\` on \\\`update/i-1.5.0\\\`\"" ''

# still listed, also with another digest, is not withdrawn
row 0 '' "ready v1.4.0 $b" '' "$offered; seen $week v1.4.0 \$b" "v1.4.0 $b"
row 0 '' '' "comment 7 Seen: \`v1.4.0\` \`$c\`" "$offered; seen $week v1.4.0 \$b" "v1.4.0 $c"
# nor is a tag that is not newer than the pin: it was merged or passed over
for tag in v1.2.0 v1.1.9 v1.1.0 v0.9.0; do
  row 0 '' '' "comment 7 $none${nl}close 7" "issue 7; offer $tag \$b" ''
  row 0 '' "$ready" '' "issue 7; offer $tag \$b; seen $week v1.3.0 $a" "$one"
done
# newer by its numbers, not by its letters
for tag in v1.2.1 v1.2.10 v1.10.0 v2.0.0 v10.0.0; do
  row 0 '' '' "comment 7 $(gone "$tag" "$b")${nl}comment 7 $none${nl}close 7" "issue 7; offer $tag \$b" ''
done
for tag in v1.9.0 v1.10.0; do
  row 0 '' '' "comment 7 No release is newer than the pinned \`v1.10.0\`.${nl}close 7" \
    "issue 7; offer $tag \$b" '' "$repository" v1.10.0 "$now"
done
# what does not offer: a stranger's line, an edited one, one that is not the first, a tag of another shape
# and a branch that is not one of an update
for other in "offer v1.4.0 $b '' stranger" "offer v1.4.0 $b '' github-actions" \
  "offer v1.4.0 $b '' 'github-actions[bot]' edited" \
  "note 7 $day \"\$(printf 'quote\\nPrepared: \`v1.4.0\` \`%s\` on \`update/i-1.4.0\`' $b)\"" \
  "note 7 $day 'Prepared: v1.4.0 $b on update/i-1.4.0'" \
  "note 7 $day 'Prepared: \`v1.4.0\` \`$b\` on \`update/i-1.4.0\` was wrong'" \
  "offer 1.4.0 $b" "offer v1.4.0-uvx $b" "offer v1.4 $b" "offer v01.4.0 $b" "offer v1.4.0 sha256:abc" \
  "offer v1.4.0 $b main" "offer v1.4.0 $b update/i" "offer v1.4.0 $b update/I-1.4.0" \
  "offer v1.4.0 $b 'update/i-1.4.0 x'" "offer v1.4.0 $b 'update/i-1.4.0)[x](https://example.com'" \
  "offer v1.4.0 $b 'x/update/i-1.4.0'" "offer v1.4.0 $b 'update/i-1.4.0\`<b>'"; do
  row 0 '' '' "comment 7 $none${nl}close 7" "issue 7; $other" ''
done
# a dated tag that was offered: withdrawn when its date gave way to another of its version, also a later one
dated_offer="issue 7; offer $new_date \$b update/i-3.7.0"
dated_gone="comment 7 $(gone "$new_date" "$b" update/i-3.7.0)"
later="comment 7 Seen: \`3.7.0-2027-01-03\` \`$c\`"
row 0 "$new_date was withdrawn" '' "$dated_gone${nl}$later" "$dated_offer" "3.7.0-2027-01-03 $c" "${dated[@]}"
row 0 '' '' "$dated_gone${nl}comment 7 No release is newer than the pinned \`3.6.0-2026-12-28\`.${nl}close 7" \
  "$dated_offer" '' "${dated[@]}"
# still listed is not withdrawn
row 0 '' "ready $new_date $b" '' "$dated_offer; seen $week $new_date \$b" "$new_date $b" "${dated[@]}"
# nor is another date of the pinned version, a tag without a date, or a date of another shape
for tag in 3.6.0-2027-01-05 3.7.0 3.7.0-2027-13-01 3.7.0-2027-01-02-r1; do
  row 0 '' '' "comment 7 No release is newer than the pinned \`3.6.0-2026-12-28\`.${nl}close 7" \
    "issue 7; offer $tag \$b update/i-3.7.0" '' "${dated[@]}"
done
# and a pin without a date passes over a dated offer
row 0 '' '' "comment 7 $none${nl}close 7" "issue 7; offer v1.4.0-2026-12-28 \$b update/i-1.4.0" ''

# A lower rebuild that gave way to a higher one was superseded, not withdrawn: once, not to merge its branch
# superseded TAG DIGEST: the comment that says so
superseded() {
  printf '%s' "Superseded: the registry lists a later rebuild than \`$1\`, which was offered with the digest \`$2\`" \
    " on the branch \`update/i-$1\`. Do not merge that branch: delete it."
}
rebuild_offer="issue 7; offer 0.25.3-r1 \$b update/i-0.25.3-r1"
later_r2="comment 7 Seen: \`0.25.3-r2\` \`$c\`"
row 0 '0.25.3-r1 was superseded' '' "comment 7 $(superseded 0.25.3-r1 "$b")${nl}$later_r2" "$rebuild_offer" \
  "0.25.3-r2 $c" "${rebuilt[@]}"
check 'it is not called withdrawn' '! grep -q "Withdrawn\|no longer lists" bodies'
# said once, also when a further rebuild appears
row 0 '' '' "comment 7 Seen: \`0.25.3-r3\` \`$a\`" \
  "$rebuild_offer; note 7 0 \"\$(superseded 0.25.3-r1 $b)\"" "0.25.3-r3 $a" "${rebuilt[@]}"
# of the pinned version too, and r10 is higher than r9
row 0 '' "ready 0.25.2-r10 $c" "comment 7 $(superseded 0.25.2-r9 "$b")" \
  "issue 7; offer 0.25.2-r9 \$b update/i-0.25.2-r9; seen $week 0.25.2-r10 $c" "0.25.2-r10 $c" "${rebuilt[@]}"
# still listed is not superseded
row 0 '' "ready 0.25.3-r1 $b" '' "$rebuild_offer; seen $week 0.25.3-r1 \$b" "0.25.3-r1 $b" "${rebuilt[@]}"
# when the listed rebuild is a lower one, or the version is gone, the offered tag was withdrawn
rebuild_gone="comment 7 $(gone 0.25.3-r2 "$b" update/i-0.25.3-r2)"
row 0 '0.25.3-r2 was withdrawn' '' "$rebuild_gone${nl}comment 7 Seen: \`0.25.3-r1\` \`$c\`" \
  'issue 7; offer 0.25.3-r2 $b update/i-0.25.3-r2' "0.25.3-r1 $c" "${rebuilt[@]}"
row 0 '0.25.3-r2 was withdrawn' '' "$rebuild_gone${nl}comment 7 Seen: \`0.25.4-r3\` \`$c\`" \
  'issue 7; offer 0.25.3-r2 $b update/i-0.25.3-r2' "0.25.4-r3 $c" "${rebuilt[@]}"
rebuild_none="No release is newer than the pinned \`0.25.2-r1\`."
row 0 '' '' "$rebuild_gone${nl}comment 7 $rebuild_none${nl}close 7" \
  'issue 7; offer 0.25.3-r2 $b update/i-0.25.3-r2' '' "${rebuilt[@]}"
# the pinned rebuild, a lower one and another shape were never an offer to take back
for tag in 0.25.2-r1 0.25.1-r9 0.25.3 0.25.3-r0 0.25.3-rc1; do
  row 0 '' '' "comment 7 $rebuild_none${nl}close 7" "issue 7; offer $tag \$b update/i-0.25.3" '' "${rebuilt[@]}"
done
# and a branch that is not one of an update does not offer
for branch in update/i-0.25.3-r0 update/i-0.25.3-r01 update/i-0.25.3-rc1 update/i-0.25.3-r; do
  row 0 '' '' "comment 7 $rebuild_none${nl}close 7" "issue 7; offer 0.25.3-r2 \$b $branch" '' "${rebuilt[@]}"
done

# a comment that cannot be written or comments that cannot be read fail the run, and nothing is closed
row 1 'HTTP 500' '' '' "$offered; FAIL_GH=comment" ''
row 1 'HTTP 500' '' '' "$offered; seen $week v1.3.0 $a; FAIL_GH=comment" "$one"
row 1 'cannot read the comments' '' '' "$offered; FAIL_GH=comments" ''

# The workflow's step: it records each image the checkout pins, and only with its own listing.
workflow="$root/.github/workflows/chart-image-updates.yaml"
ruby -ryaml -e 'puts YAML.load_file(ARGV[0])["jobs"]["record"]["steps"].find { |s| s["id"] == "record" }["run"]' \
  "$workflow" >"$tmp/step.sh"
mkdir -p "$tmp/step/scripts"
cd "$tmp/step"
cat >scripts/list-chart-images.sh <<STUB
printf '%s\n' 'a one o/a:1.0.0@$a' 'b two ghcr.io/o/b:v2.0.0@$a' 'c three o/c:3.0.0@$a' \
  'd four o/d:4.0.0@$a' 'e five o/e:5.0.0@$a'
STUB
cat >scripts/record-image-release.sh <<STUB
{ echo "\$1 \$2"; cat; echo end; } >>recorded
case \$1 in
  o/a) echo 'ready 1.2.0 $c' ;;
  o/d) exit 1 ;;
  o/e) echo 'ready 5.1.0 $b' ;;
esac
STUB
# o/c has no line: its listing failed. The other lines are of no pin here.
releases="o/a 1.0.0 1.1.0 $b
o/a 1.0.0 1.2.0 $c
ghcr.io/o/b v2.0.0 -
o/a 0.9.0 1.0.0 $a
evil/x 1.0.0 1.1.0 $a
o/d 4.0.0 4.1.0 $a
o/e 5.0.0 5.1.0 $b"
got=0
RELEASES="$releases" GITHUB_OUTPUT="$tmp/step/output" bash -e "$tmp/step.sh" >log 2>&1 || got=$?
check 'a failed image fails the step' '((got == 1))'
check 'the image without a listing is named' 'grep -q "::error::no list of releases for o/c" log'
check 'the image that cannot be recorded is named' 'grep -q "::error::cannot record the releases of o/d" log'
check 'what is recorded' '[[ $(<recorded) == "ghcr.io/o/b v2.0.0

end
o/a 1.0.0
1.1.0 $b
1.2.0 $c
end
o/d 4.0.0
4.1.0 $a
end
o/e 5.0.0
5.1.0 $b
end" ]]'
check 'what is ready, despite the failures' '[[ $(<output) == "ready<<END_OF_READY
o/a 1.2.0 $c
o/e 5.1.0 $b
END_OF_READY" ]]'

if ((failures)); then
  echo "test-record-image-release: ${failures} failed"
  exit 1
fi
echo "test-record-image-release: all passed"
