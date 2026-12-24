#!/usr/bin/env bash
# Package each chart version that the Helm index lacks, for chart-releaser to upload and index. It
# keeps the asset of a release that already exists and indexes the digest of the local file, so for
# such a release the output is its own archive, and only if that holds what a fresh one holds.
# Prints <name>=<version> for each archive written; everything else goes to stderr.
# Usage: scripts/package-unpublished-charts.sh <index.yaml> <output dir> [CHARTS]
# CHARTS defaults to ./charts. Reads GITHUB_REPOSITORY. Needs helm, ruby and, for gh, GH_TOKEN.
set -euo pipefail

fail() {
  echo "package-unpublished-charts: $*" >&2
  exit 1
}

usage='usage: package-unpublished-charts.sh <index.yaml> <output dir> [CHARTS]'
(($# == 2 || $# == 3)) && [[ -n $2 ]] || fail "$usage"
index="$1"
out="$2"
charts="${3:-charts}"
[[ -n ${GITHUB_REPOSITORY:-} ]] || fail 'GITHUB_REPOSITORY is not set'
for tool in helm gh ruby; do
  command -v "$tool" >/dev/null 2>&1 || fail "$tool not found"
done

# chart-releaser takes every *.tgz in the folder, hidden ones too
mkdir -p "$out" || fail "cannot create $out"
existing="$(find "$out/" -maxdepth 1 -name '*.tgz')" || fail "cannot read $out"
[[ -z $existing ]] || fail "$out already holds an archive: $existing"

list="$("$(dirname "${BASH_SOURCE[0]}")/list-unpublished-charts.sh" "$index" "$charts")" ||
  fail 'cannot list the unpublished charts'

work="$(mktemp -d "${TMPDIR:-/tmp}/package-unpublished-charts.XXXXXX")"
trap 'rm -rf "$work"' EXIT
mkdir "$work/fresh" "$work/released" "$work/staged"

# the list's names and versions hold no spaces or glob characters
for entry in $list; do
  name="${entry%%=*}"
  release="$name-${entry#*=}"
  archive="$work/fresh/$release.tgz"
  helm package "$charts/$name" --dependency-update --destination "$work/fresh" >&2 || fail "helm package of $charts/$name failed"
  [[ -f $archive ]] || fail "$charts/$name did not package as $release.tgz"

  # As chart-releaser does, look only for a published release: `gh release view` also finds drafts, and
  # can say "release not found" after a network error. Only gh's own 404 means there is no release.
  status=0
  assets="$(gh api "repos/$GITHUB_REPOSITORY/releases/tags/${release//+/%2B}" --jq '.assets[] | "\(.digest) \(.name)"' \
    2>"$work/gh-error")" || status=$?
  cat "$work/gh-error" >&2
  if ((status == 0)); then
    digest="$(awk -v name="$release.tgz" '$2 == name { print $1 }' <<<"$assets")"
    [[ -n $digest ]] ||
      fail "the GitHub release $release has no $release.tgz: bump the version," \
        "or the maintainer deletes the release and its tag"
    gh release download "$release" --repo "$GITHUB_REPOSITORY" --pattern "$release.tgz" --dir "$work/released" >&2 ||
      fail "cannot download $release.tgz from the GitHub release $release"
    [[ -f $work/released/$release.tgz ]] || fail "the GitHub release $release gave no $release.tgz"
    # gh can take the file of a draft that a failed run left under the same tag
    [[ $digest == "sha256:$(ruby -rdigest -e 'print Digest::SHA256.file(ARGV[0])' "$work/released/$release.tgz")" ]] ||
      fail "the $release.tgz from gh is not the published one ($digest): delete any draft release of $release"
    "$(dirname "${BASH_SOURCE[0]}")/compare-chart-archives.sh" "$archive" "$work/released/$release.tgz" ||
      fail "the GitHub release $release holds another chart than $charts/$name: bump the version"
    archive="$work/released/$release.tgz"
  elif ! grep -Fxq 'gh: Not Found (HTTP 404)' "$work/gh-error"; then
    fail "cannot tell whether the GitHub release $release exists (gh exited $status)"
  fi
  mv "$archive" "$work/staged/"
done

# only now that every chart has passed
if [[ -n $list ]]; then
  mv "$work/staged"/*.tgz "$out/"
  printf '%s\n' "$list"
fi
