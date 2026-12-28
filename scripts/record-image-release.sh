#!/usr/bin/env bash
# Keep the open issue "Image updates: <repository>": one comment for each release tag and digest newer than
# the pin. GitHub's time of that comment starts the 7-day wait, and a tag that moves to another digest gets
# a new comment, so it waits again; that comment also says not to merge a branch made for the earlier
# digest: delete it, or keep it to skip the version. With nothing newer, every such issue is closed.
# A tag newer than the pin that a "Prepared:" line on the issue offers and that is not listed any more was
# withdrawn: a comment says not to merge its branch, once for each distinct text, before any close.
# Reads "<tag> <digest>" lines, as list-image-releases.sh prints them, on stdin. Prints
# "ready <tag> <digest>" for the newest tag of the pin's major that has waited long enough at NOW (seconds
# since 1970), and nothing when there is none. A newer major is recorded for the maintainer, never ready.
# Anyone can open an issue or comment: only an open issue with exactly this title that the workflow token
# opened is read, and only comments it wrote that nobody edited.
# Usage: scripts/record-image-release.sh <repository> <pin tag> <now>
# Reads GITHUB_REPOSITORY. Needs jq and, for gh, GH_TOKEN with issues: write.
set -euo pipefail

# the author of what a workflow writes with its own token
author='github-actions[bot]'
wait_seconds=604800

fail() {
  echo "record-image-release: $*" >&2
  exit 1
}

(($# == 3)) || fail 'usage: record-image-release.sh <repository> <pin tag> <now>'
repository="$1"
pin="$2"
now="$3"
part='[a-z0-9]+([._-]+[a-z0-9]+)*'
[[ $repository =~ ^$part(/$part)*$ ]] || fail 'not a repository name'
number_re='(0|[1-9][0-9]{0,8})'
[[ $pin =~ ^(v?)$number_re\.$number_re\.$number_re(-[a-z]+)?$ ]] || fail 'the pinned tag is not [v]X.Y.Z[-suffix]'
pin_major="${BASH_REMATCH[2]}"
pin_minor="${BASH_REMATCH[3]}"
pin_patch="${BASH_REMATCH[4]}"
tag_re="${BASH_REMATCH[1]}$number_re\.$number_re\.$number_re${BASH_REMATCH[5]:-}"
line_re="^($tag_re) (sha256:[0-9a-f]{64})\$"
tag_re="^$tag_re\$"
[[ $now =~ ^[1-9][0-9]{0,11}$ ]] || fail 'the time is not in seconds since 1970'

newer() { # MAJOR MINOR PATCH: whether that version is newer than the pin
  (($1 > pin_major || ($1 == pin_major && ($2 > pin_minor || ($2 == pin_minor && $3 > pin_patch)))))
}

# one "<major> <minor> <patch> <tag> <digest>" for each line, oldest first
releases=''
while IFS= read -r line || [[ -n $line ]]; do
  [[ -n $line ]] || continue
  [[ $line =~ $line_re ]] || fail "a line on stdin is not '<tag> <digest>' of a release like $pin"
  tag="${BASH_REMATCH[1]}"
  major="${BASH_REMATCH[2]}"
  minor="${BASH_REMATCH[3]}"
  patch="${BASH_REMATCH[4]}"
  digest="${BASH_REMATCH[5]}"
  newer "$major" "$minor" "$patch" || fail "$tag is not newer than $pin"
  [[ $releases != *" $tag sha256:"* ]] || fail "$tag is listed twice"
  releases+="$major $minor $patch $tag $digest"$'\n'
done
releases="$(printf '%s' "$releases" | sort -k1,1n -k2,2n -k3,3n)"

[[ ${GITHUB_REPOSITORY:-} =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || fail 'GITHUB_REPOSITORY is not set'
command -v gh >/dev/null 2>&1 || fail 'gh not found'
command -v jq >/dev/null 2>&1 || fail 'jq not found'
api="repos/$GITHUB_REPOSITORY"
title="Image updates: $repository"

# where a person can look the image up
case $repository in
  ghcr.io/*) link="https://$repository" ;;
  *-docker.pkg.dev/*/*/*)
    host="${repository%%/*}"
    rest="${repository#*/}"
    link="https://console.cloud.google.com/artifacts/docker/${rest%%/*}/${host%-docker.pkg.dev}/${rest#*/}"
    ;;
  *.*/*) link='' ;;
  *) link="https://hub.docker.com/r/$repository/tags" ;;
esac

comment() { # NUMBER TEXT
  gh api --method POST "$api/issues/$1/comments" -f "body=$2" --silent
}

# add NAME to issue NUMBER; a label that does not exist must not stop the record
add_label() { # NUMBER NAME
  if gh api "$api/labels/$2" --silent >/dev/null 2>&1; then
    gh api --method POST "$api/issues/$1/labels" -f "labels[]=$2" --silent
  fi
}

# set $comments: those on issue NUMBER that count, one JSON object a line
read_comments() { # NUMBER
  comments="$(gh api --paginate "$api/issues/$1/comments?per_page=100" |
    jq -c --arg author "$author" '.[] | select(.user.login == $author and .created_at == .updated_at)')" ||
    fail "cannot read the comments of issue $1"
}

# Say on issue NUMBER which of the tags offered in $comments was withdrawn.
say_withdrawn() { # NUMBER
  local offers tag digest branch text
  # "<tag> <digest> <branch>" for each offer; only a whole branch name of this pattern goes into Markdown
  offers="$(jq -r '(.body // "")
    | capture("\\APrepared: `(?<tag>[A-Za-z0-9._-]+)` `(?<digest>sha256:[0-9a-f]{64})` on `(?<branch>update/[a-z0-9]+(-[a-z0-9]+)*-[0-9]+\\.[0-9]+\\.[0-9]+)`(\\r?\\n|\\z)")
    | "\(.tag) \(.digest) \(.branch)"' <<<"$comments" | sort -u)" || fail "cannot read the offers on issue $1"
  while read -r tag digest branch <&4; do
    # the listing holds every newer tag of the pin's shape, so one that it lacks is gone
    [[ $tag =~ $tag_re ]] || continue
    newer "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}" || continue
    [[ $releases != *" $tag sha256:"* ]] || continue
    text="Withdrawn: the registry no longer lists \`$tag\`, which was offered with the digest \`$digest\`"
    text+=" on the branch \`$branch\`. Do not merge that branch: delete it."
    if ! jq -es --arg text "$text" 'any(.[]; .body == $text)' <<<"$comments" >/dev/null; then
      comment "$1" "$text"
      echo "record-image-release: said on issue $1 that $tag was withdrawn" >&2
    fi
  done 4<<<"$offers"
}

# The list, not the search: the search can lag behind an issue that was just opened or closed.
numbers="$(gh api --paginate "$api/issues?state=open&creator=${author//\[bot\]/%5Bbot%5D}&per_page=100" |
  jq -r --arg title "$title" --arg author "$author" \
    '.[] | select(.title == $title and .user.login == $author and .pull_request == null) | .number' |
  sort -n)" || fail 'cannot list the open issues'

if [[ -z $releases ]]; then
  # numbers hold no spaces or glob characters
  for number in $numbers; do
    read_comments "$number"
    say_withdrawn "$number"
    comment "$number" "No release is newer than the pinned \`$pin\`."
    gh api --method PATCH "$api/issues/$number" -f state=closed -f state_reason=completed --silent
    echo "record-image-release: closed issue $number" >&2
  done
  exit 0
fi

# "<time> <id> <tag> <digest>" for each sighting that counts, in the order they were written
history=''
number="${numbers%%$'\n'*}"
if [[ -n $number ]]; then
  read_comments "$number"
  say_withdrawn "$number"
  history="$(jq -r '. as $comment
      | (.body // "")
      | capture("\\ASeen: `(?<tag>[A-Za-z0-9._-]+)` `(?<digest>sha256:[0-9a-f]{64})`(\\r?\\n|\\z)")
      | [($comment.created_at | fromdateiso8601), $comment.id, .tag, .digest] | @tsv' <<<"$comments" |
    sort -k1,1n -k2,2n)" || fail "cannot read the comments of issue $number"
else
  body="Releases of \`$repository\` that are newer than the tag the charts pin are recorded here, one comment for each tag and digest.

A release of the pinned major is proposed once it has been recorded for 7 days with the same digest. A new major is only recorded.

Only comments that this workflow wrote and nobody edited count. This issue is closed when no release is newer than the pin."
  [[ -z $link ]] || body+=$'\n\n'"$link"
  fields=(-f "title=$title" -f "body=$body")
  # a label that does not exist must not stop the record
  if gh api "$api/labels/automation" --silent >/dev/null 2>&1; then
    fields+=(-f 'labels[]=automation')
  fi
  number="$(gh api --method POST "$api/issues" "${fields[@]}" --jq .number)" || fail 'cannot open the issue'
  [[ $number =~ ^[1-9][0-9]*$ ]] || fail 'GitHub did not name the issue it opened'
  echo "record-image-release: opened issue $number: $title" >&2
fi

ready=''
# oldest first, so the newest that has waited long enough is the one left in $ready
while read -r major _ _ tag digest <&3; do
  # the digest the tag was last seen with, and since when
  seen="$(awk -F '\t' -v t="$tag" '$3 == t { if ($4 != d) { d = $4; at = $1 } } END { if (d != "") print d, at }' \
    <<<"$history")"
  read -r last since <<<"$seen"
  if [[ $last == "$digest" ]]; then
    if ((major == pin_major && now - since >= wait_seconds)); then
      ready="ready $tag $digest"
    fi
    continue
  fi

  text="Seen: \`$tag\` \`$digest\`"$'\n\n'
  if [[ -n $last ]]; then
    text+="The tag moved: it was last recorded as \`$last\`. An update branch made for the earlier digest must not be merged: delete it, or keep it to skip the version. "
  fi
  if ((major > pin_major)); then
    add_label "$number" needs-maintainer
    text+="This is a new major (the charts pin \`$pin\`). It is not applied automatically: it needs the maintainer."
  elif [[ -n $last ]]; then
    text+="Its 7-day wait starts again."
  else
    text+="Newer than the pinned \`$pin\`. Its 7-day wait starts now."
  fi
  [[ -z $link ]] || text+=$'\n\n'"$link"
  comment "$number" "$text"
  echo "record-image-release: recorded $tag on issue $number" >&2
done 3<<<"$releases"

[[ -z $ready ]] || echo "$ready"
