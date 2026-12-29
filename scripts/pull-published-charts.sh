#!/usr/bin/env bash
# Pull each chart under charts/, the library too, from a Helm repository and fail unless it holds
# what its release tag <name>-<version> packages. Each version in EXPECTED is required, and so is,
# for each chart, the one of its newest stable tag <name>-X.Y.Z on origin/main: an index that lost a
# release must fail. The index is read until it lists them all, for up to WAIT_SECONDS (default
# 900), POLL_SECONDS (default 20) apart. Then each chart is checked at its version in EXPECTED, or
# else the newest stable one that the index lists; one that it lists no such version of is skipped
# with a notice. No other version is compared. The tag must be on origin/main, and the archive must
# have the SHA-256 digest that the index gives for it: the same files in other bytes do not verify
# against the release's signature. main and the tags are fetched from origin before the required
# versions are listed, and again after the wait; a tag that differs from origin stops the run, and is
# named. OUT_DIR ends up holding the archives that passed.
# Run from the repository root of a clone whose origin has main and the release tags.
# Usage: scripts/pull-published-charts.sh REPO_URL OUT_DIR [EXPECTED]
# EXPECTED is <name>=<version> entries separated by spaces. Needs helm, git, jq and ruby.
set -euo pipefail

# names and versions reach paths, refs and the log
safe='^[A-Za-z0-9.+_-]+$'

error() {
  echo "::error::pull-published-charts: $*" >&2
}

fail() {
  error "$*"
  exit 1
}

if (($# < 2 || $# > 3)) || [[ -z $1 || $1 == -* || -z $2 ]]; then
  echo 'usage: pull-published-charts.sh REPO_URL OUT_DIR [EXPECTED]' >&2
  exit 2
fi
url="$1"
out="$2"
# Pages caches the index for 600 s, and its deployment can end after the release job does
wait_seconds="${WAIT_SECONDS:-900}"
poll_seconds="${POLL_SECONDS:-20}"
[[ $wait_seconds =~ ^[0-9]+$ && $poll_seconds =~ ^[0-9]+$ ]] || fail 'WAIT_SECONDS and POLL_SECONDS must be whole numbers'
for tool in helm git jq ruby; do
  command -v "$tool" >/dev/null 2>&1 || fail "$tool not found"
done
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

charts=''
for path in charts/*/Chart.yaml; do
  [[ -f $path ]] || fail 'no charts found under charts/: run from the repository root'
  name="${path%/Chart.yaml}"
  name="${name#charts/}"
  [[ $name =~ $safe ]] || fail 'a folder under charts/ has a name that is not of A-Z a-z 0-9 . + _ -'
  charts="$charts $name"
done

expected=''
set -f # an entry with a * must be refused, not expanded
for entry in ${3:-}; do
  [[ $entry =~ ^[A-Za-z0-9.+_-]+=[A-Za-z0-9.+_-]+$ ]] ||
    fail 'EXPECTED must be <name>=<version> entries separated by spaces'
  name="${entry%%=*}"
  [[ " $charts " == *" $name "* ]] || fail "EXPECTED names $name, which is no chart under charts/"
  [[ " $expected " != *" $name="* ]] || fail "EXPECTED names $name twice"
  expected="$expected $entry"
done
set +f

mkdir -p "$out" || fail "cannot create $out"
existing="$(find "$out/" -maxdepth 1 -name '*.tgz')" || fail "cannot read $out"
[[ -z $existing ]] || fail "$out already holds an archive: $existing"

# --quiet hides which tag git would not overwrite, so ask origin and name each one that differs
name_differing_tags() {
  local listed object ref here
  # an origin that cannot be read has no tags to compare
  listed="$(git ls-remote --tags --refs origin 2>/dev/null)" || return 0
  while read -r object ref; do
    here="$(git rev-parse --verify --quiet "$ref")" || continue
    [[ $here == "$object" ]] || error "the tag ${ref#refs/tags/} differs from origin"
  done <<<"$listed"
}

# the clone's origin/main and tags can be old: in a re-run, actions/checkout puts origin/main back to
# the run's own commit
fetch_origin() {
  git fetch --quiet --tags origin +refs/heads/main:refs/remotes/origin/main || {
    name_differing_tags
    fail 'cannot fetch main and the tags from origin'
  }
}

fetch_origin
required="$expected"
for name in $charts; do
  tags="$(git tag --list "$name-*" --merged refs/remotes/origin/main --sort=-v:refname)" ||
    fail "cannot list the release tags of $name"
  for tag in $tags; do
    version="${tag#"$name-"}"
    # not a prerelease, nor the tag of a chart whose name starts with this one's
    [[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || continue
    [[ " $required " == *" $name=$version "* ]] || required="$required $name=$version"
    break
  done
done

work="$(mktemp -d "${TMPDIR:-/tmp}/pull-published-charts.XXXXXX")"
trap 'rm -rf "$work"' EXIT
# never the user's helm repositories or caches
export HELM_REPOSITORY_CONFIG="$work/repositories.yaml"
export HELM_REPOSITORY_CACHE="$work/repository"
export HELM_CONTENT_CACHE="$work/content"

deadline=$((SECONDS + 10#$wait_seconds))
answered='' missing='' waiting=''
while :; do
  # --force-update reads the index again
  if helm repo add published "$url" --force-update >&2 &&
    all="$(helm search repo published/ --versions --devel -o json)" &&
    now="$(jq -r --arg required "$required" \
      '(($required | split(" ") | map(select(length > 0) | "published/" + .)) - map("\(.name)=\(.version)"))[]
       | ltrimstr("published/")' <<<"$all")"; then
    answered=yes
    missing="$now"
    [[ -n $missing ]] || break
  fi
  ((SECONDS < deadline)) || break
  [[ -n $waiting ]] || echo "pull-published-charts: waiting up to $wait_seconds s for the index of $url"
  waiting=yes
  sleep "$poll_seconds"
done
[[ -n $answered ]] || fail "cannot read the chart repository $url"
if [[ -n $missing ]]; then
  for entry in $missing; do
    error "the chart repository $url does not list ${entry%%=*} ${entry#*=}"
  done
  exit 1
fi
# a release can have created tags during the wait
fetch_origin
# the newest stable version of every chart, by helm's own choice
newest="$(helm search repo published/ -o json)" || fail "cannot list the charts in $url"

# index_digest NAME VERSION: print the SHA-256 that the index gives, in lower case, or fail. It reads
# the copy that helm cached and pulls from: a second download could be of a newer index.
index_digest() {
  ruby -Eutf-8:utf-8 -ryaml -rdate -e '
    index = YAML.safe_load(File.read(ARGV[0]), permitted_classes: [Date, Time], aliases: true)
    entry = index["entries"].fetch(ARGV[1]).find { |release| release["version"] == ARGV[2] }
    digest = entry && entry["digest"].to_s[/\A(?:sha256:)?(\h{64})\z/, 1]
    digest ? puts(digest.downcase) : exit(1)
  ' "$HELM_REPOSITORY_CACHE/published-index.yaml" "$1" "$2"
}

# check_chart NAME VERSION: fail unless the served archive has the index's digest and holds what the
# release tag packages.
# It is called in a condition, where set -e does nothing: every step returns on its own.
check_chart() {
  local name="$1" version="$2" tag="$1-$2" archive="$1-$2.tgz" dir="$work/check/$1" listed actual

  git rev-parse --verify --quiet "refs/tags/$tag^{commit}" >/dev/null || {
    error "$name $version: there is no tag $tag"
    return 1
  }
  git merge-base --is-ancestor "refs/tags/$tag" refs/remotes/origin/main || {
    error "$name $version: the tag $tag is not on origin/main"
    return 1
  }
  mkdir -p "$dir/tag" "$dir/pulled" "$dir/built" || return 1
  # before the pull: Helm 4 fails on a digest that is not hex, without saying which chart's it is
  listed="$(index_digest "$name" "$version")" || {
    error "$name $version: the index of $url gives no SHA-256 digest of 64 hex digits"
    return 1
  }
  { helm pull "published/$name" --version "$version" --destination "$dir/pulled" >&2 &&
    [[ -f $dir/pulled/$archive ]]; } || {
    error "$name $version: cannot pull $archive from $url"
    return 1
  }
  actual="$(ruby -rdigest -e 'print Digest::SHA256.file(ARGV[0]).hexdigest' "$dir/pulled/$archive")"
  [[ $actual == "$listed" ]] || {
    error "$name $version: $archive has SHA-256 $actual, the index of $url lists $listed"
    return 1
  }
  git archive "refs/tags/$tag" charts | tar -x -C "$dir/tag" || {
    error "$name $version: cannot unpack charts/ at tag $tag"
    return 1
  }
  # a repository file of its own, so that packaging does not read the index again
  { HELM_REPOSITORY_CONFIG="$dir/repositories.yaml" helm package "$dir/tag/charts/$name" --dependency-update \
    --destination "$dir/built" >&2 && [[ -f $dir/built/$archive ]]; } || {
    error "$name $version: the chart at tag $tag does not package as $archive"
    return 1
  }
  "$script_dir/compare-chart-archives.sh" "$dir/built/$archive" "$dir/pulled/$archive" || {
    error "$name $version: the published archive is not what tag $tag packages"
    return 1
  }
  mv "$dir/pulled/$archive" "$out/"
}

checked=0 status=0
for name in $charts; do
  version=''
  for entry in $expected; do
    [[ ${entry%%=*} != "$name" ]] || version="${entry#*=}"
  done
  [[ -n $version ]] ||
    version="$(jq -r --arg name "published/$name" '.[] | select(.name == $name) | .version' <<<"$newest")"
  if [[ -z $version ]]; then
    echo "::notice::$url lists no stable version of $name: not checked"
    continue
  fi
  checked=$((checked + 1))
  if [[ ! $version =~ $safe ]]; then
    error "$name: the version that $url lists is not of A-Z a-z 0-9 . + _ -"
    status=1
  elif check_chart "$name" "$version"; then
    echo "pull-published-charts: $name $version equals its release tag"
  else
    status=1
  fi
done
((checked)) || fail "no chart was checked: $url lists none of the charts under charts/"
exit "$status"
