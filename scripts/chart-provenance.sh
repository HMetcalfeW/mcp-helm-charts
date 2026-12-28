#!/usr/bin/env bash
# Sign Helm archives in the approved job and verify chart/provenance pairs in each release job.

published_assets() { # RELEASE TAG
  local tag="$1"
  gh api "repos/$GITHUB_REPOSITORY/releases/tags/${tag//+/%2B}" --jq '.assets[] | [.digest, .name] | @tsv'
}

asset_digest() { # ASSET LIST, FILE NAME
  awk -F '\t' -v name="$2" '$2 == name { print $1 }' <<<"$1"
}

file_digest() {
  ruby -rdigest -e 'print Digest::SHA256.file(ARGV[0]).hexdigest' "$1"
}

download_release_asset() { # TAG, ASSET LIST, FILE NAME, DESTINATION
  local tag="$1" assets="$2" name="$3" dest="$4" digest
  digest="$(asset_digest "$assets" "$name")"
  [[ $digest =~ ^sha256:[0-9a-f]{64}$ ]] ||
    fail "the GitHub release $tag has no $name: bump the version, or the maintainer deletes the release and its tag (missing or invalid asset digest)"
  gh release download "$tag" --repo "$GITHUB_REPOSITORY" --pattern "$name" --dir "$dest" >&2 ||
    fail "cannot download $name from the GitHub release $tag"
  [[ -f $dest/$name ]] || fail "the GitHub release $tag gave no $name"
  # gh can take the file of a draft that a failed run left under the same tag.
  [[ $digest == "sha256:$(file_digest "$dest/$name")" ]] ||
    fail "the $name from gh is not the published one ($digest): delete any draft release of $tag"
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

if [[ ${BASH_SOURCE[0]} != "$0" ]]; then
  return 0
fi

# Remove the signing secrets from the environment before launching any child process.
set +ax
set -euo pipefail
umask 077
keyring_data=${HELM_SIGNING_KEYRING_B64:-}
passphrase=${HELM_SIGNING_PASSPHRASE:-}
unset HELM_SIGNING_KEYRING_B64 HELM_SIGNING_PASSPHRASE

fail() {
  echo "chart-provenance: $*" >&2
  exit 1
}

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
signing_uid='MCP Helm Charts Release Signing'
work="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}"/chart-provenance.XXXXXX)"
trap 'rm -rf -- "$work"' EXIT
trap 'exit 1' HUP INT TERM
shopt -s dotglob

public_keyring() {
  local key="$script_dir/../keys/helm.asc" pin="$script_dir/../keys/helm.fingerprint"
  local fingerprint keys armor
  [[ -f $key && -f $pin ]] || fail 'configure the reviewed Helm public key and its fingerprint under keys/'
  fingerprint="$(<"$pin")"
  [[ $fingerprint =~ ^[0-9A-F]{40}$ ]] || fail 'invalid pinned Helm key fingerprint'
  # GnuPG can stop at the first armored block when reading a file.
  armor="$(LC_ALL=C awk '/^-----BEGIN PGP |^-----END PGP / { sub(/\r$/, ""); print }' "$key")"
  [[ $armor == $'-----BEGIN PGP PUBLIC KEY BLOCK-----\n-----END PGP PUBLIC KEY BLOCK-----' ]] ||
    fail 'the Helm public key must contain exactly the pinned public primary key'
  mkdir "$work/gnupg"
  local gpg_cmd=(gpg --no-options --batch --no-autostart --homedir "$work/gnupg")
  keys="$("${gpg_cmd[@]}" --with-colons --import-options show-only --dry-run --import "$key")" ||
    fail 'cannot read the Helm public key'
  # Each primary key must appear as a public key, followed by its fingerprint.
  [[ $(awk -F: '$1 == "sec" || $1 == "ssb" { print "secret" }
    $1 == "pub" { print $1; primary = 1 }
    $1 == "fpr" && primary { print $10; primary = 0 }' <<<"$keys") == $'pub\n'"$fingerprint" ]] ||
    fail 'the Helm public key must contain exactly the pinned public primary key'
  # Canonicalize the validated public key without importing it into an agent.
  "${gpg_cmd[@]}" --import-options import-export --import "$key" >"$work/public.gpg" ||
    fail 'cannot export the Helm public key'
  [[ -s $work/public.gpg ]] || fail 'the exported Helm public key is empty'
}

verify_archive() {
  local archive="$1"
  [[ -f $archive && -f $archive.prov ]] || fail "missing archive or provenance for $archive"
  [[ -f $work/public.gpg ]] || public_keyring
  helm verify "$archive" --keyring "$work/public.gpg" >&2 || fail "provenance verification failed for $archive"
}

in_list() { # ENTRY, SPACE- OR NEWLINE-SEPARATED LIST
  local item
  for item in $2; do
    [[ $item != "$1" ]] || return 0
  done
  return 1
}

archive_name() { # CHART=VERSION
  [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9._-]*=[A-Za-z0-9][A-Za-z0-9.+_-]*$ ]] || fail "invalid chart entry: $1"
  printf '%s-%s.tgz\n' "${1%%=*}" "${1#*=}"
}

check_files() { # DIR, EXPECTED CHART LIST, SUBSET WITHOUT PROVENANCE
  local dir="$1" list="$2" fresh="$3" file entry expected=''
  [[ -d $dir && ! -L $dir ]] || fail "missing package directory: $dir"
  for entry in $list; do
    file="$(archive_name "$entry")"
    expected+=" $file"
    if ! in_list "$entry" "$fresh"; then
      expected+=" $file.prov"
    fi
  done
  for file in $expected; do
    [[ -f $dir/$file && ! -L $dir/$file ]] || fail "missing package file: $dir/$file"
  done
  for file in "$dir"/*; do
    [[ -e $file || -L $file ]] || continue
    in_list "${file##*/}" "$expected" || fail "unexpected package file: $file"
  done
}

empty_output() {
  mkdir -p -- "$1"
  check_files "$1" '' ''
}

sign() { # PREFLIGHT DIR, OUTPUT DIR, CHARTS DIR, LIST, FRESH LIST
  local preflight="$1" out="$2" charts="$3" list="$4" fresh="$5" entry archive
  check_files "$preflight" "$list" "$fresh"
  empty_output "$out"
  mkdir "$work/pairs"
  if [[ -n $fresh ]]; then
    [[ -n $keyring_data && -n $passphrase ]] || fail 'Helm signing keyring or passphrase is missing'
    public_keyring
    printf '%s' "$keyring_data" | base64 --decode >"$work/private.gpg" || fail 'invalid Helm signing keyring encoding'
    printf '%s' "$passphrase" >"$work/passphrase"
  fi
  unset keyring_data passphrase
  for entry in $fresh; do
    in_list "$entry" "$list" || fail "fresh chart was not in the preflight: $entry"
    helm package "$charts/${entry%%=*}" --dependency-update --destination "$work/pairs" --sign --key "$signing_uid" \
      --keyring "$work/private.gpg" --passphrase-file "$work/passphrase" >&2 ||
      fail "Helm signing failed for $entry"
  done
  rm -f -- "$work/private.gpg" "$work/passphrase"
  for entry in $list; do
    archive="$(archive_name "$entry")"
    if ! in_list "$entry" "$fresh"; then
      cp -- "$preflight/$archive" "$preflight/$archive.prov" "$work/pairs/"
    fi
    verify_archive "$work/pairs/$archive"
  done
  check_files "$work/pairs" "$list" ''
  if [[ -n $list ]]; then
    mv -- "$work/pairs/"* "$out/"
  fi
}

select_pairs() { # PREFLIGHT DIR, APPROVED DIR, OUTPUT DIR, PENDING LIST, FRESH LIST, APPROVED LIST
  local preflight="$1" approved_dir="$2" out="$3" list="$4" fresh="$5" approved="$6" entry archive source
  check_files "$approved_dir" "$approved" ''
  check_files "$preflight" "$list" "$fresh"
  empty_output "$out"
  mkdir "$work/pairs"
  for entry in $list; do
    in_list "$entry" "$approved" || fail "$entry has no pair from the approved signing job"
    archive="$(archive_name "$entry")"
    source="$preflight"
    if in_list "$entry" "$fresh"; then
      source="$approved_dir"
    fi
    verify_archive "$source/$archive"
    cp -- "$source/$archive" "$source/$archive.prov" "$work/pairs/"
  done
  if [[ -n $list ]]; then
    mv -- "$work/pairs/"* "$out/"
  fi
}

check_published() { # INDEX, STAGED DIR, CHART LIST
  local index="$1" staged="$2" list="$3" entry archive assets file
  check_files "$staged" "$list" ''
  for entry in $list; do
    archive="$(archive_name "$entry")"
    check_index "$index" "${entry%%=*}" "${entry#*=}" "$staged/$archive"
    assets="$(published_assets "${archive%.tgz}")" || fail "cannot read the published release for $archive"
    for file in "$archive" "$archive.prov"; do
      [[ $(asset_digest "$assets" "$file") == "sha256:$(file_digest "$staged/$file")" ]] ||
        fail "the staged and published $file differ"
    done
  done
}

case ${1:-}:$# in
  verify:2) verify_archive "$2" ;;
  sign:6) sign "${@:2}" ;;
  select:7) select_pairs "${@:2}" ;;
  check-published:4) check_published "${@:2}" ;;
  *) fail 'usage: chart-provenance.sh {verify|sign|select|check-published} ...' ;;
esac
