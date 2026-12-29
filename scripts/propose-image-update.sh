#!/usr/bin/env bash
# Put the update of <repository> to <tag>@<digest> on the branch update/<name>-<version>,
# as one commit made through GitHub's API so that GitHub signs it, then comment on the image's issue with
# a link that opens the pull request. It opens none. The comment starts with a "Prepared:" line that names
# the tag, digest and branch.
# A branch that exists is never deleted, moved or added to. It is fetched, one commit deep, and what its
# files under charts/ hold decides: with <tag>@<digest> and a "Prepared:" line for it on the issue there is
# nothing to do; without that line a short comment offers the branch; without <tag>@<digest> a comment says
# not to merge it.
# Run at the root of a clean checkout of main. The digest is looked up again before anything is written.
# For a new branch update-chart-image.sh then changes the tree. The branch is made last, only for a commit
# that GitHub reports as verified, and is deleted again if the comment cannot be written, so that the next
# run tries once more. A refusal of the updater fails every run.
# Only comments that the workflow token wrote and nobody edited are read. A refusal, and a branch without
# <tag>@<digest>, are each commented once for each distinct text.
# <tag> and the pin are [v]X.Y.Z, with or without a suffix: lower-case letters, the number of a rebuild,
# -r<N> with N from 1, or the date of a build, -<yyyy-mm-dd>.
# <name> is supergateway for that image, whatever it is pinned as; the image's own name, the last part of
# its repository, for any other helm test image; and otherwise the one chart that pins it.
# <version> is X.Y.Z, and X.Y.Z-r<N> for a rebuild, so that two rebuilds of a version never share a branch.
# Usage: scripts/propose-image-update.sh <repository> <tag> <digest>
# Reads GITHUB_REPOSITORY. Needs git, jq and, for gh, GH_TOKEN with contents: write and issues: write.
set -euo pipefail

# the author of what a workflow opens with its own token
author='github-actions[bot]'

fail() {
  echo "propose-image-update: $*" >&2
  exit 1
}

(($# == 3)) || fail 'usage: propose-image-update.sh <repository> <tag> <digest>'
repository="$1"
tag="$2"
digest="$3"
part='[a-z0-9]+([._-]+[a-z0-9]+)*'
[[ $repository =~ ^$part(/$part)*$ ]] || fail 'not a repository name'
number_re='(0|[1-9][0-9]{0,8})'
date_re='[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])'
rebuild_re='-r[1-9][0-9]{0,8}'
tag_re="^v?$number_re\.$number_re\.$number_re(-[a-z]+|$rebuild_re|-$date_re)?\$"
[[ $tag =~ $tag_re ]] ||
  fail 'the tag is not [v]X.Y.Z, [v]X.Y.Z-<letters>, [v]X.Y.Z-r<N> or [v]X.Y.Z-<yyyy-mm-dd>'
version="${BASH_REMATCH[1]}.${BASH_REMATCH[2]}.${BASH_REMATCH[3]}"
[[ ${BASH_REMATCH[4]:-} != -r[1-9]* ]] || version+="${BASH_REMATCH[4]}"
[[ $digest =~ ^sha256:[0-9a-f]{64}$ ]] || fail 'not a sha256 digest'
[[ ${GITHUB_REPOSITORY:-} =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || fail 'GITHUB_REPOSITORY is not set'
for tool in git gh jq; do
  command -v "$tool" >/dev/null 2>&1 || fail "$tool not found"
done
api="repos/$GITHUB_REPOSITORY"

top="$(git rev-parse --show-toplevel)" || fail 'not in a git checkout'
cd "$top"
changed="$(git status --porcelain)" || fail 'cannot read the state of the checkout'
[[ -z $changed ]] || fail 'the checkout has changes'
head="$(git rev-parse HEAD)"
main="$(git ls-remote origin refs/heads/main)" || fail 'cannot look up main'
[[ $main == "$head"$'\t'refs/heads/main ]] || fail 'the checkout is not at the head of main'

# the one pin of this repository, and the chart it is the server of, if it is one chart's own
images="$(bash scripts/list-chart-images.sh)" || fail 'cannot list the images of the charts'
pinned="$(awk -v wanted="$repository" '{
  ref = $3
  sub(/@.*/, "", ref)
  tag = ref
  sub(/.*:/, "", tag)
  if (substr(ref, 1, length(ref) - length(tag) - 1) == wanted)
    print $1, $2, tag, substr($3, index($3, "@") + 1)
}' <<<"$images")"
[[ -n $pinned ]] || fail "no chart pins $repository"
[[ $(awk '{ print $3, $4 }' <<<"$pinned" | sort -u | wc -l) -eq 1 ]] || fail "the charts pin $repository differently"
read -r chart image pin _ <<<"$pinned"
# every chart may pin supergateway or a helm test image, so such an image is named for itself
name=''
if grep -qE ' supergateway ' <<<"$pinned"; then
  name=supergateway
elif grep -qE ' helm-test ' <<<"$pinned"; then
  name="${repository##*/}"
fi
if [[ -n $name ]]; then
  image="$name" scope=charts
else
  [[ $(awk '{ print $1 }' <<<"$pinned" | sort -u | wc -l) -eq 1 ]] || fail "more than one chart pins $repository"
  name="$chart" scope="$chart"
fi
[[ $name =~ ^[a-z0-9]+(-[a-z0-9]+)*$ && $image =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || fail 'not a chart or image name'
[[ $pin =~ $tag_re ]] ||
  fail 'the pinned tag is not [v]X.Y.Z, [v]X.Y.Z-<letters>, [v]X.Y.Z-r<N> or [v]X.Y.Z-<yyyy-mm-dd>'
branch="update/$name-$version"

# the issue comes first: without it a branch would have no one to tell
title="Image updates: $repository"
numbers="$(gh api --paginate "$api/issues?state=open&creator=${author//\[bot\]/%5Bbot%5D}&per_page=100" |
  jq -r --arg title "$title" --arg author "$author" \
    '.[] | select(.title == $title and .user.login == $author and .pull_request == null) | .number' |
  sort -n)" || fail 'cannot list the open issues'
issue="${numbers%%$'\n'*}"
[[ -n $issue ]] || fail "there is no open issue \"$title\""

comment() { # TEXT
  gh api --method POST "$api/issues/$issue/comments" -f "body=$1" --silent
}

# Whether a comment on the issue that this workflow wrote and nobody edited is TEXT (whole), or has TEXT as
# its first line (line). Comments that cannot be listed stop the script.
said() { # whole|line TEXT
  local matches
  matches="$(gh api --paginate "$api/issues/$issue/comments?per_page=100" |
    jq -r --arg author "$author" --arg how "$1" --arg text "$2" \
      '.[] | select(.user.login == $author and .created_at == .updated_at) | .body // ""
        | select(if $how == "whole" then . == $text else startswith($text + "\n") end) | "x"')" ||
    fail "cannot list the comments of issue $issue"
  [[ -n $matches ]]
}

look_up_again() {
  local releases
  releases="$(bash scripts/list-image-releases.sh "$repository:$pin")" || fail 'cannot look the digest up again'
  grep -qxF -- "$tag $digest" <<<"$releases" || fail "$tag is not listed with the digest $digest any more: not proposed"
}

# the first line of every comment that offers the branch
prepared="Prepared: \`$tag\` \`$digest\` on \`$branch\`"

# a lookup that fails says nothing about the branch
found="$(git ls-remote --heads origin "refs/heads/$branch")" || fail "cannot tell whether $branch exists"
if awk -v ref="refs/heads/$branch" '$2 == ref { found = 1 } END { exit !found }' <<<"$found"; then
  # the checkout is shallow and has no credentials: the repository is public
  git fetch --quiet --no-tags --depth=1 origin "refs/heads/$branch" || fail "cannot fetch $branch"
  # git grep exits 1 when nothing matches, and higher when it cannot search
  missing=0
  git grep -q -F -e "$tag@$digest" FETCH_HEAD -- charts || missing=$?
  ((missing <= 1)) || fail "cannot search $branch"
  if ((missing == 0)); then
    if said line "$prepared"; then
      echo "propose-image-update: the branch $branch holds $tag with this digest and was offered: nothing to do"
      exit 0
    fi
    look_up_again
    comment "$prepared

The branch \`$branch\` holds \`$tag\` with this digest, but no comment here offered it. [Compare it with \`main\`](https://github.com/$GITHUB_REPOSITORY/compare/main...$branch).

Delete the branch and the next run prepares it again, with the full comment." ||
      fail "cannot comment on issue $issue"
    echo "propose-image-update: commented on issue $issue that the branch $branch holds $tag"
  else
    other="The branch \`$branch\` does not hold \`$tag\` with the digest that has now waited 7 days, \`$digest\`: the tag moved after the branch was made, or the branch was changed. Do not merge it.

Delete the branch and the next run makes it again from \`main\`. Keep it to skip version \`$version\`."
    if ! said whole "$other"; then
      look_up_again
      comment "$other" || fail "cannot comment on issue $issue"
    fi
    echo "propose-image-update: the branch $branch does not hold $tag with this digest: issue $issue says so"
  fi
  exit 0
fi

look_up_again

tmp="$(mktemp -d "${TMPDIR:-/tmp}/propose-image-update.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

# FILE as an indented code block: nothing in it becomes a mention, a link or markup
quote() {
  tr -d '\000-\010\013-\037\177' <"$1" |
    awk 'NR <= 100 { print "    " substr($0, 1, 300) } END { if (NR > 100) print "    (" NR - 100 " more lines: see the log of the run)" }'
}

if ! bash scripts/update-chart-image.sh "$repository" "$tag" "$digest" >"$tmp/mentions" 2>"$tmp/reason"; then
  cat "$tmp/mentions" "$tmp/reason" >&2
  refusal="The update to \`$tag\` (\`$digest\`) was not prepared. The updater said:

$(quote "$tmp/reason")"
  # the run fails every day while the updater refuses; the issue says so once
  said whole "$refusal" || comment "$refusal" || echo 'propose-image-update: cannot comment the reason' >&2
  fail 'the updater refused'
fi
cat "$tmp/mentions"

# What changed, and the tree git makes of it, in an index of its own: nothing is staged in the checkout.
GIT_INDEX_FILE="$tmp/index" git read-tree HEAD
GIT_INDEX_FILE="$tmp/index" git add -A
GIT_INDEX_FILE="$tmp/index" git -c core.quotepath=true diff --cached --raw --no-abbrev --no-renames HEAD >"$tmp/changes"
tree="$(GIT_INDEX_FILE="$tmp/index" git write-tree)"
[[ -s $tmp/changes ]] || fail 'the updater changed nothing'

# An update adds and changes ordinary files. A script or a symlink that changed, or became an ordinary
# file, is not one.
: >"$tmp/entries"
charts=''
library=' '
while IFS=$'\t' read -r meta path <&3; do
  read -r old_mode new_mode _ blob status <<<"${meta#:}"
  [[ $path =~ ^[A-Za-z0-9._/-]+$ ]] || fail "not a path an update changes: $path"
  [[ $new_mode == 100644 && ($status == A || ($status == M && $old_mode == 100644)) ]] ||
    fail "$path: only ordinary files are added or changed, not $old_mode to $new_mode ($status)"
  git cat-file blob "$blob" | jq -Rs --arg path "$path" \
    '{path: $path, mode: "100644", type: "blob", content: .}' >>"$tmp/entries"

  if [[ $path =~ ^charts/([a-z0-9-]+)/Chart\.yaml$ && $status == M ]]; then
    moved="${BASH_REMATCH[1]}"
    old="$(git show "HEAD:$path" | awk '$1 == "version:" { print $2; exit }')"
    new="$(awk '$1 == "version:" { print $2; exit }' "$path")"
    [[ $old =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $new =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "$path: cannot read the version"
    if [[ $old != "$new" ]]; then
      charts+="- \`$moved\` $old to $new"$'\n'
      [[ $moved != mcp-common ]] || library=x
    fi
  fi
done 3<"$tmp/changes"
[[ -n $charts ]] || fail 'the updater moved no chart version'

# GitHub has to build exactly the tree that git has here: every content, path and mode
jq -s --arg base "$(git rev-parse 'HEAD^{tree}')" '{base_tree: $base, tree: .}' "$tmp/entries" >"$tmp/tree.json"
built="$(gh api --method POST "$api/git/trees" --input "$tmp/tree.json" --jq .sha)" || fail 'cannot create the tree'
[[ $built == "$tree" ]] || fail 'the tree GitHub built is not the one git has here'

# no author, committer or signature: with any of them GitHub does not sign
subject="feat($scope): update $image to $tag"
jq -n --arg message "$subject" --arg tree "$tree" --arg parent "$head" \
  '{message: $message, tree: $tree, parents: [$parent]}' >"$tmp/commit.json"
gh api --method POST "$api/git/commits" --input "$tmp/commit.json" >"$tmp/commit" || fail 'cannot create the commit'
commit="$(jq -r '.sha | strings' "$tmp/commit")"
[[ $commit =~ ^[0-9a-f]{40}$ ]] || fail 'GitHub did not name the commit it made'
jq -e '.verification.verified == true' "$tmp/commit" >/dev/null ||
  fail "GitHub does not report the commit as verified ($(jq -r '.verification.reason' "$tmp/commit")): no branch is made"

# the headings and checklist of .github/PULL_REQUEST_TEMPLATE.md
library_box="- [$library] Library change: every chart built on \`mcp-common\` has the new pin, \`Chart.lock\`, version and release notes"
body="## Summary

Moves the pinned image \`$repository\` from \`$pin\` to \`$tag\`. The Chart image updates workflow made the branch.

Recorded in #$issue.

If the branch conflicts with \`main\`, because another update was merged first, delete it and the next run of the workflow makes it again.

## Chart(s) affected

$charts
## Type of change

- [ ] New chart
- [ ] Bug fix
- [x] Enhancement to existing chart
- [$library] Library (\`mcp-common\`) change
- [ ] CI / tooling
- [ ] Documentation

## Checklist

- [ ] \`make ci\` passes
- [x] Chart \`version\` bumped (SemVer) for each changed chart (if a chart changed)
- [x] \`artifacthub.io/changes\` rewritten for this version (if a chart changed)
- [x] Release notes in \`docs/releases/<chart>-<version>.md\` for each bumped chart
$library_box
- [x] No generated file edited by hand; \`make sync-shared-chart-files\` run if a source file changed
- [ ] Positive and negative tests for each behaviour change
- [ ] \`charts/mcp-server/values.schema.json\` updated (if values changed)
- [ ] No secrets in values examples, args, docs or commits
- [ ] Docs updated (chart README where one exists, NOTES, ROADMAP)
- [ ] Official image verified from upstream (new chart or image change)

## Upstream verification

\`$repository:$tag@$digest\`: the tag was listed with this digest by the registry when the branch was made. Not checked: upstream's release notes and source, the image's platforms and the server's behaviour. The comment on the issue names the lines that still mention the old version, if any.

## Testing performed

Only the updater's own checks of the shared files and release notes. Not run on this branch: \`make ci\`, helm-unittest, \`ct lint\`, the Trivy scans and any kind install. CI runs on the pull request.

## Breaking changes

Not assessed: read upstream's release notes before the merge."

url="https://github.com/$GITHUB_REPOSITORY/compare/main...$branch?quick_pull=1"
url+="&title=$(jq -rn --arg text "$subject" '$text | @uri')&body=$(jq -rn --arg text "$body" '$text | @uri')"
# parentheses would end the link early in Markdown
url="${url//\(/%28}"
url="${url//\)/%29}"

mentions='No other line names the old version.'
if [[ -s $tmp/mentions ]]; then
  mentions="Check these lines before the merge. Each names an old version or cites the image as its source:

$(quote "$tmp/mentions")"
fi
report="$prepared

The update to \`$tag\` is on the branch \`$branch\`, in one commit that GitHub reports as verified. No pull request is open yet.

Image: \`$repository\` \`$pin\` to \`$tag\`, digest \`$digest\`

Charts:

$charts
[Open the pull request]($url)

If the branch conflicts with \`main\`, because another update was merged first, delete it and the next run makes it again.

To skip this version, keep the branch: while it exists nothing more is prepared for \`$version\`, but a deleted branch is made again on the next run while \`$tag\` is still the newest release that has waited 7 days.

$mentions"

gh api --method POST "$api/git/refs" -f "ref=refs/heads/$branch" -f "sha=$commit" --silent ||
  fail "cannot create the branch $branch"
if ! comment "$report"; then
  gh api --method DELETE "$api/git/refs/heads/$branch" --silent ||
    fail "cannot comment on issue $issue, nor delete the branch $branch: delete it by hand"
  fail "cannot comment on issue $issue: deleted the branch $branch"
fi
echo "propose-image-update: made $branch and commented on issue $issue"
