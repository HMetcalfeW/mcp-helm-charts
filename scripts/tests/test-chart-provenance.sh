#!/usr/bin/env bash
# Exercise the private signing step and the public release checks with real Helm and disposable keys.
set -euo pipefail
umask 077

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# A short path keeps GnuPG's Unix sockets within the platform's path limit.
tmp="$(mktemp -d /tmp/helm-provenance-test.XXXXXX)"
cleanup() {
  gpgconf --homedir "$tmp/gpg" --kill gpg-agent || true
  rm -rf -- "$tmp"
}
trap cleanup EXIT
cd "$tmp"

mkdir gpg work scripts bin keys releases charts
export RUNNER_TEMP="$tmp/work" GITHUB_REPOSITORY=octo/charts
export HELM_CONFIG_HOME="$tmp/config" HELM_DATA_HOME="$tmp/data" HELM_CACHE_HOME="$tmp/cache"
for tool in gpg gpgconf ruby helm; do
  command -v "$tool" >/dev/null || { echo "$tool is required for the provenance tests" >&2; exit 1; }
done
cp "$repo"/scripts/{chart-provenance,list-unpublished-charts,package-unpublished-charts}.sh scripts/
if [[ -f $repo/scripts/compare-chart-archives.sh ]]; then
  cp "$repo/scripts/compare-chart-archives.sh" scripts/
fi
provenance="$tmp/scripts/chart-provenance.sh"
packager="$tmp/scripts/package-unpublished-charts.sh"
real_helm="$(command -v helm)"
export REAL_HELM="$real_helm" RELEASES="$tmp/releases"
cat >bin/helm <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
if [[ -n ${HELM_SIGNING_KEYRING_B64+x} || -n ${HELM_SIGNING_PASSPHRASE+x} ]]; then
  echo 'Helm received the signing environment' >&2
  exit 1
fi
exec "$REAL_HELM" "$@"
STUB
cat >bin/gh <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
case "$1" in
  api)
    tag="${2##*/}"
    if [[ ! -d $RELEASES/$tag ]]; then
      echo 'gh: Not Found (HTTP 404)' >&2
      exit 1
    fi
    cd "$RELEASES/$tag"
    for asset in *; do
      if [[ -f $asset ]]; then
        printf 'sha256:%s\t%s\n' "$(ruby -rdigest -e 'print Digest::SHA256.file(ARGV.first).hexdigest' "$asset")" "$asset"
      fi
    done
    ;;
  release) cp "$RELEASES/$3/$7" "$9/$7" ;;
  *) exit 1 ;;
esac
STUB
chmod +x bin/*
export PATH="$tmp/bin:$PATH"

fail() { echo "test-chart-provenance: $*" >&2; exit 1; }
reject() { # EXPECTED_ERROR COMMAND [ARG...]
  local expected="$1"
  shift
  if "$@" >"$tmp/log" 2>&1; then
    fail "accepted a case that should fail with: $expected"
  fi
  grep -Fq "$expected" "$tmp/log" || { tail -n 15 "$tmp/log" >&2; fail "expected: $expected"; }
  [[ -z $(find "$RUNNER_TEMP" -mindepth 1 -print) ]] || fail 'temporary signing files survived a failure'
}

printf '%s' 'test fixture passphrase' >passphrase
gpg_fixture=(gpg --no-options --homedir "$tmp/gpg" --batch --pinentry-mode loopback --passphrase-file "$tmp/passphrase")
uid='MCP Helm Charts Release Signing'
for fixture in trusted other; do
  email="$fixture@example.invalid"
  "${gpg_fixture[@]}" --quick-generate-key "$uid <$email>" rsa2048 sign 1d
  "${gpg_fixture[@]}" --rfc4880 --export-secret-keys "$email" >"$fixture.gpg"
  "${gpg_fixture[@]}" --armor --export "$email" >"$fixture.asc"
  "${gpg_fixture[@]}" --with-colons --fingerprint "$email" |
    awk -F: '$1 == "fpr" { print $10 }' >"$fixture.fingerprint"
done
cp trusted.asc keys/helm.asc
cp trusted.fingerprint keys/helm.fingerprint

reviewed_key="$repo/keys/helm.asc"
reviewed_pin="$(<"$repo/keys/helm.fingerprint")"
key_records="$("${gpg_fixture[@]}" --with-colons --show-keys "$reviewed_key")"
primary="$(awk -F: '$1 == "pub" { print $1; primary = 1 }
  $1 == "sec" || $1 == "ssb" { print $1 }
  $1 == "fpr" && primary { print $10; primary = 0 }' <<<"$key_records")"
[[ $reviewed_pin =~ ^[0-9A-F]{40}$ && $primary == $'pub\n'"$reviewed_pin" ]] ||
  fail 'the reviewed Helm public key does not match its fingerprint pin'

ruby -ryaml -rdigest - "$repo" "$reviewed_pin" "$(<other.fingerprint)" <<'RUBY'
repo, fingerprint, other_fingerprint = ARGV
chart = YAML.safe_load(File.read(File.join(repo, 'charts/mcp-server/Chart.yaml')))
annotation = YAML.safe_load(chart.fetch('annotations').fetch('artifacthub.io/signKey'))
immutable_url = %r{\Ahttps://raw\.githubusercontent\.com/HMetcalfeW/mcp-helm-charts/[0-9a-f]{40}/keys/helm\.asc\z}
matches_key = ->(entry) do
  entry.is_a?(Hash) && entry['fingerprint'] == fingerprint && immutable_url.match?(entry['url'].to_s)
end
abort 'Artifact Hub must advertise the reviewed key at an immutable URL' unless matches_key.call(annotation)
abort 'accepted a mismatched Artifact Hub fingerprint' if matches_key.call(annotation.merge('fingerprint' => other_fingerprint))
mutable_url = annotation.fetch('url').sub(%r{/[0-9a-f]{40}/}, '/main/')
abort 'accepted a mutable Artifact Hub key URL' if matches_key.call(annotation.merge('url' => mutable_url))

guide = File.read(File.join(repo, 'README.md'))
key_digest = Digest::SHA256.file(File.join(repo, 'keys/helm.asc')).hexdigest
unless guide.include?(fingerprint) && guide.include?(annotation.fetch('url')) && guide.include?(key_digest)
  abort 'the verification guide must match the reviewed signing key'
end
RUBY

mkdir -p charts/demo
printf '%s\n' 'apiVersion: v2' 'name: demo' 'version: 1.2.3' >charts/demo/Chart.yaml
printf '%s\n' 'apiVersion: v1' 'entries: {}' >index.yaml
entry=demo=1.2.3
archive=demo-1.2.3.tgz
export FRESH_CHARTS_FILE="$tmp/fresh"
[[ $("$packager" index.yaml preflight) == "$entry" && $(<fresh) == "$entry" ]] || fail 'fresh chart was not selected'
[[ -f preflight/$archive && ! -e preflight/$archive.prov ]] || fail 'preflight did not stage an unsigned chart'

sign_with() {
  local key="$1" pass="$2" out="$3"
  HELM_SIGNING_KEYRING_B64="$key" HELM_SIGNING_PASSPHRASE="$pass" \
    "$provenance" sign preflight "$out" charts "$entry" "$entry"
}
trusted="$(base64 <trusted.gpg)"
other="$(base64 <other.gpg)"
reject 'keyring or passphrase is missing' sign_with '' "$(<passphrase)" missing-secret
reject 'keyring or passphrase is missing' sign_with "$trusted" '' missing-passphrase
reject 'Helm signing failed' sign_with "$trusted" incorrect wrong-passphrase
reject 'provenance verification failed' sign_with "$other" "$(<passphrase)" wrong-key
[[ -z $(find missing-secret missing-passphrase wrong-passphrase wrong-key -type f -print) ]] ||
  fail 'failed signing left publishable files'

sign_with "$trusted" "$(<passphrase)" approved
unset trusted other
[[ -z $(find "$RUNNER_TEMP" -mindepth 1 -print) ]] || fail 'temporary signing files survived success'
"$provenance" verify "approved/$archive"

mv keys/helm.asc keys/backup.asc
reject 'configure the reviewed Helm public key' "$provenance" verify "approved/$archive"
mv keys/backup.asc keys/helm.asc
cp other.fingerprint keys/helm.fingerprint
reject 'exactly the pinned public primary key' "$provenance" verify "approved/$archive"
cp trusted.fingerprint keys/helm.fingerprint
cat trusted.asc other.asc >keys/helm.asc
reject 'exactly the pinned public primary key' "$provenance" verify "approved/$archive"
cp trusted.gpg keys/helm.asc
reject 'exactly the pinned public primary key' "$provenance" verify "approved/$archive"
cp trusted.asc keys/helm.asc

cp -R approved changed
printf '%s\n' changed >>"changed/$archive"
reject 'provenance verification failed' "$provenance" verify "changed/$archive"
cp "approved/$archive" "changed/$archive"
printf '%s\n' changed >"changed/$archive.prov"
reject 'provenance verification failed' "$provenance" verify "changed/$archive"

"$provenance" select preflight approved selected "$entry" "$entry" "$entry"
cmp "selected/$archive" "approved/$archive"
cmp "selected/$archive.prov" "approved/$archive.prov"
touch approved/.unexpected
reject 'unexpected package file' "$provenance" select preflight approved unexpected "$entry" "$entry" "$entry"
rm approved/.unexpected
mkdir empty
reject 'no pair from the approved signing job' "$provenance" select preflight empty unapproved "$entry" "$entry" ''

mkdir "releases/${archive%.tgz}"
released="releases/${archive%.tgz}"
cp "approved/$archive" "$released/"
reject "has no $archive.prov" "$packager" index.yaml partial
cp "changed/$archive.prov" "$released/"
reject 'provenance verification failed' "$packager" index.yaml invalid
cp "approved/$archive.prov" "$released/"
[[ $("$packager" index.yaml reused) == "$entry" && ! -s fresh ]] || fail 'existing pair was marked fresh'
cmp "$released/$archive" "reused/$archive"
cmp "$released/$archive.prov" "reused/$archive.prov"
"$provenance" sign reused retried missing-charts "$entry" ''
cmp "$released/$archive" "retried/$archive"
cmp "$released/$archive.prov" "retried/$archive.prov"
"$provenance" select reused changed preferred "$entry" '' "$entry"
cmp "$released/$archive" "preferred/$archive"
cmp "$released/$archive.prov" "preferred/$archive.prov"

reject 'does not list demo 1.2.3' "$provenance" check-published index.yaml selected "$entry"
digest="$(ruby -rdigest -e 'print Digest::SHA256.file(ARGV.first).hexdigest' "selected/$archive")"
printf '%s\n' 'entries:' '  demo:' '  - version: 1.2.3' "    digest: $digest" >indexed.yaml
"$provenance" check-published indexed.yaml selected "$entry"
printf '%s\n' changed >"$released/$archive.prov"
reject "published $archive.prov differ" "$provenance" check-published indexed.yaml selected "$entry"
[[ -z $("$packager" indexed.yaml indexed) && ! -s fresh ]] || fail 'indexed chart is still pending'
"$provenance" select indexed approved skipped '' '' "$entry"
[[ -z $(find skipped -type f -print) ]] || fail 'the publisher selected a chart already indexed'

# A chart built on a library chart beside it, with its lock committed: signing has to build the
# dependency itself.
mkdir -p dep/common/templates dep/consumer/templates
printf '%s\n' 'apiVersion: v2' 'name: common' 'type: library' 'version: 0.1.0' >dep/common/Chart.yaml
printf '%s\n' '{{- define "common.cm" -}}' 'apiVersion: v1' 'kind: ConfigMap' 'metadata: {name: x}' \
  '{{- end }}' >dep/common/templates/_cm.tpl
printf '%s\n' 'apiVersion: v2' 'name: consumer' 'version: 1.0.0' \
  'dependencies:' '  - {name: common, version: 0.1.0, repository: "file://../common"}' >dep/consumer/Chart.yaml
echo '{{ include "common.cm" . }}' >dep/consumer/templates/cm.yaml
helm dependency update --skip-refresh dep/consumer >/dev/null
cp dep/consumer/Chart.lock committed.lock

dep_entries="$("$packager" index.yaml dep-preflight dep)"
[[ $dep_entries == $'common=0.1.0\nconsumer=1.0.0' ]] || fail 'the library and its consumer were not selected'
rm -r dep/consumer/charts # as in a fresh checkout
sign_dep() { # PREFLIGHT DIR, OUTPUT DIR, LIST
  HELM_SIGNING_KEYRING_B64="$(base64 <trusted.gpg)" HELM_SIGNING_PASSPHRASE="$(<passphrase)" \
    "$provenance" sign "$1" "$2" dep "$3" "$3"
}
sign_dep dep-preflight dep-signed "$dep_entries"
for file in common-0.1.0.tgz consumer-1.0.0.tgz; do
  "$provenance" verify "dep-signed/$file"
  "$tmp/scripts/compare-chart-archives.sh" "dep-preflight/$file" "dep-signed/$file" ||
    fail "the signed $file is not the plain package"
done
[[ $(tar -tzf dep-signed/consumer-1.0.0.tgz) == *consumer/charts/common/templates/_cm.tpl* ]] ||
  fail 'the signed chart does not hold its library'
cmp committed.lock dep/consumer/Chart.lock || fail 'signing rewrote the lock'

# the library moves on, the pin does not, and the copy built before is still there
printf '%s\n' 'apiVersion: v2' 'name: common' 'type: library' 'version: 0.2.0' >dep/common/Chart.yaml
[[ -f dep/consumer/charts/common-0.1.0.tgz ]] || fail 'the stale dependency case has no stale copy'
mkdir dep-stale
cp dep-preflight/consumer-1.0.0.tgz dep-stale/
reject 'Helm signing failed for consumer=1.0.0' sign_dep dep-stale dep-stale-signed consumer=1.0.0
grep -Fq "can't get a valid version" "$tmp/log" || fail 'signing did not fail on the stale pin'
[[ -z $(find dep-stale-signed -type f -print) ]] || fail 'a stale pin left publishable files'
cmp committed.lock dep/consumer/Chart.lock || fail 'a failed signing rewrote the lock'

ruby -ryaml - "$repo/.github/workflows/release.yaml" <<'RUBY'
jobs = YAML.safe_load(File.read(ARGV.first)).fetch('jobs')
signer = jobs.fetch('sign-helm')
publisher = jobs.fetch('release')
oci = jobs.fetch('sign-oci')
abort 'insecure signing job permissions' unless signer['environment'] == 'release' &&
  signer['needs'] == 'test' && signer['permissions'] == { 'contents' => 'read' }
abort 'unsafe publisher permissions or ordering' unless publisher['needs'] == 'sign-helm' &&
  publisher['permissions'] == { 'actions' => 'read', 'contents' => 'write' } &&
  publisher.dig('concurrency', 'group') == 'release' && !publisher.key?('environment')
abort 'missing OCI signing scope' unless oci['permissions'] ==
  { 'contents' => 'read', 'packages' => 'write', 'id-token' => 'write' } && !oci.key?('environment')
secret_steps = jobs.values.flat_map { |job| job.fetch('steps', []) }.select do |step|
  step.fetch('env', {}).keys.any? { |key| key.start_with?('HELM_SIGNING_') }
end
sd = signer['steps'].find { |step| step['run'].to_s.include?('chart-provenance.sh sign') }
abort 'Helm private key exposure outside signing step' unless secret_steps == [sd]
download = publisher['steps'].find { |step| step.fetch('uses', '').start_with?('actions/download-artifact@') }
abort 'publisher does not use an explicit same-run artifact ID' unless
  download.dig('with', 'artifact-ids') == '${{ needs.sign-helm.outputs.artifact-id }}' &&
  download.dig('with', 'run-id') == '${{ github.run_id }}' && !download.fetch('with').key?('name')
RUBY

echo 'test-chart-provenance: all passed'
