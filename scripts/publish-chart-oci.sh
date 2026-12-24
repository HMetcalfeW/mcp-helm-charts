#!/usr/bin/env bash
# Publish one chart to an OCI registry and sign it with cosign, keyless. The archive is the one of the
# chart's GitHub release; it must have the SHA-256 that the published Helm index lists and hold what
# the chart dir packages to. A tag with another chart fails. A tag with this chart is left alone if
# this workflow's signature on it verifies, and is pushed again if not, so running it again completes
# the work. Only a digest that helm push returned in the same run is signed.
# Prints a Markdown line with the reference and digest; everything else goes to stderr.
# Usage: scripts/publish-chart-oci.sh oci://<registry>/<path> <chart dir> <index.yaml>
# Reads GITHUB_REPOSITORY. Needs helm and cosign logged in to the registry, GH_TOKEN for gh,
# and, to sign, the job's OIDC token.
set -euo pipefail

fail() {
  echo "publish-chart-oci: $*" >&2
  exit 1
}

(($# == 3)) && [[ $1 == oci://?* ]] ||
  fail 'usage: publish-chart-oci.sh oci://<registry>/<path> <chart dir> <index.yaml>'
remote="${1%/}"
chart="${2%/}"
index="$3"
[[ -n ${GITHUB_REPOSITORY:-} ]] || fail 'GITHUB_REPOSITORY is not set'
for tool in helm cosign gh ruby; do
  command -v "$tool" >/dev/null 2>&1 || fail "$tool not found"
done

# Print "<name> <version>" of a Chart.yaml.
read_chart() {
  ruby -Eutf-8:utf-8 -ryaml -rdate - "$1" <<'RUBY'
# encoding: utf-8
path = ARGV.first
begin
  chart = YAML.safe_load(File.read(path), permitted_classes: [Date, Time], aliases: true)
rescue SystemCallError, ArgumentError, Psych::Exception => e
  abort "#{path}: cannot be read as YAML: #{e.message}"
end
abort "#{path}: not a mapping" unless chart.is_a?(Hash)

# both end up in file names, a glob, a registry reference and the job summary
puts %w[name version].map { |key|
  value = chart[key]
  next value if value.is_a?(String) && value =~ /\A[A-Za-z0-9.+_-]+\z/

  abort "#{path}: #{key} #{value.inspect} must be a string of A-Z a-z 0-9 . + _ -"
}.join(' ')
RUBY
}

# Fail unless the Helm index lists this version with the SHA-256 of the archive.
check_index() { # INDEX NAME VERSION ARCHIVE
  ruby -Eutf-8:utf-8 -ryaml -rdate -rdigest - "$@" <<'RUBY'
# encoding: utf-8
index_path, name, version, archive = ARGV
begin
  index = YAML.safe_load(File.read(index_path), permitted_classes: [Date, Time], aliases: true)
rescue SystemCallError, ArgumentError, Psych::Exception => e
  abort "#{index_path}: cannot be read as YAML: #{e.message}"
end
entries = index['entries'] if index.is_a?(Hash)
abort "#{index_path}: not a Helm index: no entries mapping" unless entries.is_a?(Hash)
releases = entries.fetch(name, [])
unless releases.is_a?(Array) && releases.all? { |release| release.is_a?(Hash) }
  abort "#{index_path}: entries.#{name} is not a list of releases"
end

entry = releases.find { |release| release['version'] == version }
abort "#{index_path}: does not list #{name} #{version}" unless entry

digest = entry['digest']
unless digest.is_a?(String) && digest =~ /\A[0-9a-f]{64}\z/
  abort "#{index_path}: #{name} #{version} has no SHA-256 digest"
end
actual = Digest::SHA256.file(archive).hexdigest
abort "#{name}-#{version}.tgz has SHA-256 #{actual}, the index lists #{digest}" unless actual == digest
RUBY
}

meta="$(read_chart "$chart/Chart.yaml")" || fail "cannot read the chart in $chart"
read -r name version <<<"$meta"

release="$name-$version"
repository="${remote#oci://}/$name"
tagged="$repository:${version//+/_}" # helm writes + as _ in a tag

work="$(mktemp -d "${TMPDIR:-/tmp}/publish-chart-oci.XXXXXX")"
trap 'rm -rf "$work"' EXIT
mkdir "$work/release" "$work/fresh" "$work/pulled"

archive="$work/release/$release.tgz"
gh release download "$release" --repo "$GITHUB_REPOSITORY" --pattern "$release.tgz" --dir "$work/release" >&2 ||
  fail "cannot download $release.tgz from the GitHub release $release"
[[ -f $archive ]] || fail "the GitHub release $release gave no $release.tgz"
# Before any registry call: only what the Helm repository serves is pushed or signed.
check_index "$index" "$name" "$version" "$archive" ||
  fail "$release.tgz cannot be matched to the published index; nothing was pushed or signed"
# Write access is enough to change the release and the index together, but not `main`.
helm package "$chart" --dependency-update --destination "$work/fresh" >&2 ||
  fail "helm package of $chart failed; nothing was pushed or signed"
"$(dirname "${BASH_SOURCE[0]}")/compare-chart-archives.sh" "$work/fresh/$release.tgz" "$archive" ||
  fail "$release.tgz cannot be matched to the chart in $chart; nothing was pushed or signed"

read_digest() { # from helm's output
  digest="$(sed -n 's/^Digest: //p' <<<"$output")"
  [[ $digest =~ ^sha256:[0-9a-f]{64}$ ]] || fail "helm printed no digest for $tagged"
}
# Signed and verified by digest, so that nothing can be swapped in under the tag.
verify() {
  cosign verify \
    --certificate-identity "https://github.com/$GITHUB_REPOSITORY/.github/workflows/release.yaml@refs/heads/main" \
    --certificate-oidc-issuer https://token.actions.githubusercontent.com \
    "$repository@$digest" >/dev/null
}

# Only helm's own "not found" for this very tag means it is absent. Any other error stops here.
signed=
status=0
output="$(helm pull "$remote/$name" --version "$version" --destination "$work/pulled" 2>&1)" || status=$?
printf '%s\n' "$output" >&2
if ((status == 0)); then
  pulled=("$work"/pulled/*.tgz)
  cmp -s "$archive" "${pulled[0]}" ||
    fail "$tagged exists and is not the $release.tgz of the GitHub release; it is not overwritten"
  read_digest
  if verify; then
    signed=1
  else
    echo "publish-chart-oci: no signature of this workflow on $repository@$digest, pushing again" >&2
  fi
elif ! grep -Fxq "Error: $tagged: not found" <<<"$output"; then
  fail "cannot tell whether $tagged exists (helm pull exited $status); nothing was pushed"
fi

# helm pull shows only the chart in a manifest, which may hold more. So a pulled digest is never
# signed: the archive is pushed, and what helm made from it is.
if [[ -z $signed ]]; then
  status=0
  output="$(helm push "$archive" "$remote" 2>&1)" || status=$?
  printf '%s\n' "$output" >&2
  ((status == 0)) || fail "helm push of $tagged failed"
  read_digest
  cosign sign --yes "$repository@$digest" >&2 || fail "cosign sign failed for $repository@$digest"
  verify || fail "$repository@$digest does not verify after signing"
fi

# shellcheck disable=SC2016 # the backticks are Markdown
printf -- '- `%s` `%s`\n' "$tagged" "$digest"
