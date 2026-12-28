#!/usr/bin/env bash
# Keep one open GitHub issue, titled TITLE, for a scheduled check while it fails.
# fail: open the issue, with the automation label if the repository has it, or comment on the open one.
# pass: close it with a comment. cancelled or skipped: do nothing, the check gave no answer.
# success and failure, a GitHub job's results, are read as pass and fail.
# Only an issue with exactly that title that the workflow token opened is touched: anyone can open one.
# The issue holds fixed text and the run link, never what the check found.
# Usage: scripts/report-scheduled-failure.sh <title> <run-url> <pass|fail|cancelled|skipped>
# Reads GITHUB_REPOSITORY. Needs jq and, for gh, GH_TOKEN with issues: write.
set -euo pipefail

# the author of what a workflow opens with its own token
author='github-actions[bot]'
label=automation

fail() {
  echo "report-scheduled-failure: $*" >&2
  exit 1
}

usage='usage: report-scheduled-failure.sh <title> <run-url> <pass|fail|cancelled|skipped>'
(($# == 3)) || fail "$usage"
title="$1"
run_url="$2"
[[ -n $title && $title != *$'\n'* ]] || fail 'the title must be one line'
[[ $run_url =~ ^https://github\.com/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+/actions/runs/[0-9]+(/attempts/[0-9]+)?$ ]] ||
  fail 'the run URL is not the URL of a workflow run'
case "$3" in
  pass | success) result=pass ;;
  fail | failure) result=fail ;;
  cancelled | skipped)
    echo "report-scheduled-failure: '$title' was $3: its issue is left as it is"
    exit 0
    ;;
  *) fail "$usage" ;;
esac
[[ -n ${GITHUB_REPOSITORY:-} ]] || fail 'GITHUB_REPOSITORY is not set'
command -v gh >/dev/null 2>&1 || fail 'gh not found'
command -v jq >/dev/null 2>&1 || fail 'jq not found'
repo="repos/$GITHUB_REPOSITORY"

comment() { # NUMBER TEXT
  gh api --method POST "$repo/issues/$1/comments" -f "body=$2" --silent
}

# The list, not the search: the search can lag behind an issue that was just opened or closed.
numbers="$(gh api --paginate "$repo/issues?state=open&creator=${author//\[bot\]/%5Bbot%5D}&per_page=100" |
  jq -r --arg title "$title" --arg author "$author" \
    '.[] | select(.title == $title and .user.login == $author and .pull_request == null) | .number')" ||
  fail 'cannot list the open issues'

if [[ $result == fail ]]; then
  if [[ -n $numbers ]]; then
    number="$(sort -n <<<"$numbers" | head -n 1)"
    comment "$number" "The check failed again: $run_url"
    echo "report-scheduled-failure: commented on issue $number"
  else
    body="A scheduled check failed. The log of the run says what it found: $run_url

This issue is closed by the next run in which the check passes."
    fields=(-f "title=$title" -f "body=$body")
    # a label that does not exist must not stop the report
    if gh api "$repo/labels/$label" --silent >/dev/null 2>&1; then
      fields+=(-f "labels[]=$label")
    fi
    gh api --method POST "$repo/issues" "${fields[@]}" --silent
    echo "report-scheduled-failure: opened an issue: $title"
  fi
else
  # numbers hold no spaces or glob characters
  for number in $numbers; do
    comment "$number" "The check passed again: $run_url"
    gh api --method PATCH "$repo/issues/$number" -f state=closed -f state_reason=completed --silent
    echo "report-scheduled-failure: closed issue $number"
  done
fi
