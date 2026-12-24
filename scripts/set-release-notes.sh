#!/usr/bin/env bash
# Set the body of each chart's GitHub release, <name>-<version>, from NOTES/<name>-<version>.md.
# Safe to repeat. A chart without notes stops it before any release is edited; a release that
# cannot be edited, or does not exist, fails it after the other charts are done.
# Usage: scripts/set-release-notes.sh [CHARTS] [NOTES]   (defaults: ./charts ./docs/releases)
# Reads GITHUB_REPOSITORY. Needs ruby and, for gh, GH_TOKEN.
set -euo pipefail

fail() {
  echo "set-release-notes: $*" >&2
  exit 1
}

(($# <= 2)) || fail 'usage: set-release-notes.sh [CHARTS] [NOTES]'
charts="${1:-charts}"
notes="${2:-docs/releases}"
[[ -n ${GITHUB_REPOSITORY:-} ]] || fail 'GITHUB_REPOSITORY is not set'
command -v gh >/dev/null 2>&1 || fail 'gh not found'

releases="$("$(dirname "${BASH_SOURCE[0]}")/check-release-notes.sh" "$charts" "$notes")" ||
  fail 'no release was edited'

status=0
# the tags hold no spaces or glob characters
for release in $releases; do
  # by the id of the published release: `gh release edit` can take a draft that a failed run left
  if ! { id="$(gh api "repos/$GITHUB_REPOSITORY/releases/tags/${release//+/%2B}" --jq .id)" &&
    gh api --method PATCH "repos/$GITHUB_REPOSITORY/releases/$id" -F "body=@$notes/$release.md" --silent; }; then
    echo "set-release-notes: cannot set the notes of the release $release" >&2
    status=1
  fi
done
exit "$status"
