#!/usr/bin/env bash
# Package each chart version that the Helm index lacks, for chart-releaser to upload and index. It
# keeps the asset of a release that already exists and indexes the digest of the local file, so for
# such a release the output is its own archive, and only if that holds what a fresh one holds.
# Prints <name>=<version> for each archive written; everything else goes to stderr.
# Usage: scripts/package-unpublished-charts.sh <index.yaml> <output dir> [CHARTS]
# CHARTS defaults to ./charts. FRESH_CHARTS_FILE, if set, receives only entries with no release.
# Reads GITHUB_REPOSITORY. Needs helm, ruby and, for gh, GH_TOKEN.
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
script_dir="$(dirname "${BASH_SOURCE[0]}")"
# shellcheck source=chart-provenance.sh
source "$script_dir/chart-provenance.sh"

# chart-releaser takes every *.tgz in the folder, hidden ones too
mkdir -p "$out" || fail "cannot create $out"
existing="$(find "$out/" -maxdepth 1 \( -name '*.tgz' -o -name '*.tgz.prov' \))" || fail "cannot read $out"
[[ -z $existing ]] || fail "$out already holds an archive: $existing"

# Fail unless two chart archives hold the same entries, each a tar header and its data. Whole headers
# are compared, bar mtime and checksum, so that no two tar readers can see different names, types or
# link targets. The released archive is untrusted and is not extracted.
same_content() { # FRESH RELEASED
  ruby -rzlib -rdigest - "$@" <<'RUBY'
def entries(path)
  tar = File.open(path, 'rb') do |io|
    gzip = Zlib::GzipReader.new(io, external_encoding: Encoding::BINARY)
    data = gzip.read.b
    # helm reads every gzip member, this reader only the first
    raise 'data after the gzip stream' unless gzip.unused.to_s.empty? && io.read.empty?

    data
  end
  list = []
  extended = ''.b
  offset = 0
  loop do
    header = tar.byteslice(offset, 512)
    raise 'truncated tar' unless header && header.bytesize == 512
    break if header.count("\0") == 512

    size = header.byteslice(124, 12)[/\A([0-7]+)[ \0]*\z/, 1]
    raise 'unreadable entry size' unless size

    size = size.to_i(8)
    data = tar.byteslice(offset + 512, size)
    raise 'truncated tar' unless data && data.bytesize == size

    header[136, 20] = "\0" * 20 # mtime and checksum
    entry = header + Digest::SHA256.digest(data)
    # a PAX header renames the entry after it, so the two are compared as one
    if header[156] == 'x'
      extended << entry
    else
      list << extended + entry
      extended = ''.b
    end
    offset += 512 + (size + 511) / 512 * 512
  end
  rest = tar.byteslice(offset, tar.bytesize - offset)
  raise 'data after the end of the tar' unless rest.count("\0") == rest.bytesize

  (list << extended).sort
end

begin
  fresh, released = ARGV.map { |path| entries(path) }
rescue StandardError => e
  abort "cannot read an archive: #{e.message}"
end
abort 'the archives differ' unless fresh == released
RUBY
}

list="$("$script_dir/list-unpublished-charts.sh" "$index" "$charts")" ||
  fail 'cannot list the unpublished charts'

work="$(mktemp -d "${TMPDIR:-/tmp}/package-unpublished-charts.XXXXXX")"
trap 'rm -rf "$work"' EXIT
mkdir "$work/fresh" "$work/released" "$work/staged"
touch "$work/fresh-list"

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
  assets="$(published_assets "$release" 2>"$work/gh-error")" || status=$?
  cat "$work/gh-error" >&2
  if ((status == 0)); then
    download_release_asset "$release" "$assets" "$release.tgz" "$work/released"
    same_content "$archive" "$work/released/$release.tgz" ||
      fail "the GitHub release $release holds another chart than $charts/$name: bump the version"
    download_release_asset "$release" "$assets" "$release.tgz.prov" "$work/released"
    "$script_dir/chart-provenance.sh" verify "$work/released/$release.tgz"
    mv "$work/released/$release.tgz" "$work/released/$release.tgz.prov" "$work/staged/"
  elif grep -Fxq 'gh: Not Found (HTTP 404)' "$work/gh-error"; then
    printf '%s\n' "$entry" >>"$work/fresh-list"
    mv "$archive" "$work/staged/"
  else
    fail "cannot tell whether the GitHub release $release exists (gh exited $status)"
  fi
done

# only now that every chart has passed
if [[ -n ${FRESH_CHARTS_FILE:-} ]]; then
  cp -- "$work/fresh-list" "$FRESH_CHARTS_FILE"
fi
if [[ -n $list ]]; then
  mv "$work/staged/"* "$out/"
  printf '%s\n' "$list"
fi
