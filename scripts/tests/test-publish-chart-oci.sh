#!/usr/bin/env bash
# Tests for scripts/publish-chart-oci.sh, with stub helm, cosign and gh; `helm package` is the real one.
# PUBLISHER=/path runs them against another copy, with its helper scripts next to it.
# shellcheck disable=SC2016 # stub bodies are literal, and each case's change is eval'd inside its fixture
# shellcheck disable=SC2034 # some variables are read only by eval'd conditions
set -euo pipefail

publisher="${PUBLISHER:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/publish-chart-oci.sh}"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/publish-oci-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
failures=0

# The provenance suite runs real Helm verification. Use a stub for the publisher's release and registry tests.
mkdir "$tmp/scripts"
cp "$publisher" "${publisher%/*}/compare-chart-archives.sh" "$tmp/scripts/"
cp "${publisher%/*}/chart-provenance.sh" "$tmp/scripts/provenance-functions.sh"
cat >"$tmp/scripts/chart-provenance.sh" <<'STUB'
#!/usr/bin/env bash
if [[ ${BASH_SOURCE[0]} != "$0" ]]; then
  source "${BASH_SOURCE[0]%/*}/provenance-functions.sh"
else
  [[ $1 == verify && -f $2.prov && -z ${FAIL_PROOF:-} ]] ||
    { echo 'failed Helm provenance verification' >&2; exit 1; }
fi
STUB
chmod +x "$tmp/scripts/chart-provenance.sh"

export STATE="$tmp/state"
REAL_HELM="$(command -v helm)" || { echo 'test-publish-chart-oci: helm not found' >&2; exit 1; }
export REAL_HELM
# the manifest digest of a tag that was there before, and the one helm push makes
found="sha256:$(printf 'a%.0s' {1..64})"
pushed="sha256:$(printf 'c%.0s' {1..64})"
export FOUND="$found" PUSHED="$pushed"
ref=ghcr.io/octo/charts/demo
verify="cosign verify --certificate-identity https://github.com/Octo/charts-repo/.github/workflows/release.yaml@refs/heads/main \
--certificate-oidc-issuer https://token.actions.githubusercontent.com $ref@"
sign="cosign sign --yes $ref@"

# The stubs log each call to $STATE/calls. $STATE/registry holds one file per tag, and its .digest
# once pushed, $STATE/releases the release assets, and $STATE/signed the signed references. FAIL_* and
# NO_* variables break them.
mkdir "$tmp/bin"
stub() { # NAME, body on stdin
  {
    printf '%s\n' '#!/usr/bin/env bash' 'set -euo pipefail' "printf '%s\\n' \"${1} \$*\" >>\"\$STATE/calls\""
    cat
  } >"$tmp/bin/$1"
  chmod +x "$tmp/bin/$1"
}
stub helm <<'STUB'
report() { # VERB DIGEST
  if [[ ${NO_DIGEST:-} != "$1" ]]; then
    printf 'Digest: %s\n' "$2" >&2
  fi
  if [[ ${EXTRA_DIGEST_VERB:-} == "$1" ]]; then
    printf 'Digest: %s\n' "$EXTRA_DIGEST" >&2
  fi
}
case "$1" in
  package) exec "$REAL_HELM" "$@" ;;
  pull) # pull REMOTE/NAME --version V --destination DIR [--prov]
    name="${2##*/}" repository="${2#oci://}"
    tag="${4//+/_}"
    if [[ -n ${FAIL_PULL:-} ]]; then
      printf '%s\n' "$FAIL_PULL" >&2
      exit 1
    fi
    if [[ ! -f $STATE/registry/$name:$tag ]]; then
      echo "Error: $repository:$tag: not found" >&2
      exit 1
    fi
    cp "$STATE/registry/$name:$tag" "$6/$name-$4.tgz"
    if [[ ${7:-} == --prov && -f $STATE/registry/$name:$tag.prov ]]; then
      cp "$STATE/registry/$name:$tag.prov" "$6/$name-$4.tgz.prov"
    fi
    echo "Pulled: $repository:$tag" >&2
    report pull "$(cat "$STATE/registry/$name:$tag.digest" 2>/dev/null || echo "$FOUND")"
    ;;
  push) # push ARCHIVE REMOTE
    if [[ -n ${FAIL_PUSH:-} ]]; then
      echo 'Error: unexpected status: 500 Internal Server Error' >&2
      exit 1
    fi
    base="${2##*/}"
    base="${base%.tgz}"
    name="${base%%-[0-9]*}"
    version="${base#"$name"-}"
    cp "$2" "$STATE/registry/$name:${version//+/_}"
    if [[ -f $2.prov ]]; then
      cp "$2.prov" "$STATE/registry/$name:${version//+/_}.prov"
    fi
    echo "$PUSHED" >"$STATE/registry/$name:${version//+/_}.digest"
    echo "Pushed: ${3#oci://}/$name:${version//+/_}" >&2
    report push "$PUSHED"
    ;;
esac
STUB
stub cosign <<'STUB'
case "$1" in
  verify) # ... REF
    if [[ -z ${FAIL_VERIFY:-} ]] && grep -Fxq -- "${!#}" "$STATE/signed" 2>/dev/null; then
      echo '[{"critical":{}}]'
    else
      echo 'Error: no signatures found' >&2
      exit 10
    fi
    ;;
  sign) # --yes REF
    [[ -z ${FAIL_SIGN:-} ]] || exit 1
    echo 'tlog entry created'
    echo "$3" >>"$STATE/signed"
    ;;
esac
STUB
stub gh <<'STUB'
if [[ $1 == api ]]; then
  tag="${2##*/}"
  cd "$STATE/releases/${tag//%2B/+}"
  for asset in *.tgz *.tgz.prov; do
    [[ -f $asset ]] || continue
    if [[ $asset == *.tgz && ${ARCHIVE_DIGEST+x} ]]; then
      [[ -n $ARCHIVE_DIGEST ]] || continue
      digest="$ARCHIVE_DIGEST"
    else
      digest="sha256:$(ruby -rdigest -e 'print Digest::SHA256.file(ARGV.first).hexdigest' "$asset")"
      [[ ${WRONG_ASSET_DIGEST:-} != "$asset" ]] || digest="sha256:$(printf '0%.0s' {1..64})"
    fi
    printf '%s\t%s\n' "$digest" "$asset"
  done
  exit 0
fi
# release download TAG --repo R --pattern FILE --dir DIR
[[ -z ${NO_ASSET:-} ]] || exit 0
if [[ $5 != Octo/charts-repo || ! -f $STATE/releases/$3/$7 ]]; then
  echo 'release not found' >&2
  exit 1
fi
mkdir -p "$9"
cp "$STATE/releases/$3/$7" "$9/$7"
STUB

# fixture: chart demo 1.2.3 with a GitHub release and in the index, nothing in the registry yet
fixture() {
  cd "$tmp"
  rm -rf work "$STATE"
  mkdir -p work/charts/demo/templates "$STATE/registry" "$STATE/releases"
  cd work
  echo 'key: value' >charts/demo/values.yaml
  printf '%s\n' 'apiVersion: v1' 'kind: ConfigMap' 'metadata: {name: x}' >charts/demo/templates/cm.yaml
  chart_version 1.2.3
  : >"$STATE/calls"
  unset FAIL_PULL FAIL_PUSH FAIL_SIGN FAIL_VERIFY NO_DIGEST NO_ASSET EXTRA_DIGEST EXTRA_DIGEST_VERB
  unset ARCHIVE_DIGEST FAIL_PROOF WRONG_ASSET_DIGEST
}
chart_version() { # VERSION
  printf '%s\n' 'apiVersion: v2' 'name: demo' "version: $1" >charts/demo/Chart.yaml
  release "$1"
}
# release VERSION: the GitHub release gets the chart as it is now, recompressed so that a fresh archive
# differs in bytes, and the index its digest
release() {
  local archive="$STATE/releases/demo-$1/demo-$1.tgz"
  helm package charts/demo --destination "${archive%/*}" >/dev/null
  gzip -dc "$archive" | gzip -n >"$archive.new"
  mv "$archive.new" "$archive"
  printf 'proof of demo %s\n' "$1" >"$archive.prov"
  write_index "$1" "$(sha256 "$archive")"
}
# tamper CHANGE: release and index rewritten to a changed chart, the chart dir left as it was
tamper() {
  cp -R charts/demo "$tmp/original"
  eval "$1"
  release 1.2.3
  rm -r charts/demo
  mv "$tmp/original" charts/demo
}
sha256() { ruby -rdigest -e 'print Digest::SHA256.file(ARGV.first).hexdigest' "$1"; }
# index.yaml lists an older release first, so the entry has to be picked by its version
write_index() { # VERSION DIGEST (empty: an entry without one)
  printf '%s\n' 'apiVersion: v1' 'entries:' '  demo:' \
    '  - version: 1.0.0' "    digest: $(printf '0%.0s' {1..64})" \
    "  - version: $1" ${2:+"    digest: $2"} >index.yaml
}
published() {
  cp "$STATE/releases/demo-1.2.3/demo-1.2.3.tgz" "$STATE/registry/demo:1.2.3"
  cp "$STATE/releases/demo-1.2.3/demo-1.2.3.tgz.prov" "$STATE/registry/demo:1.2.3.prov"
}
signed() { echo "$ref@$1" >>"$STATE/signed"; } # DIGEST

# run [ARG...]: run the publisher, keeping its status, stdout, stderr and calls
run() {
  (($#)) || set -- oci://ghcr.io/octo/charts charts/demo/ index.yaml
  : >"$STATE/calls"
  status=0
  out="$(GITHUB_REPOSITORY="${repository-Octo/charts-repo}" PATH="${run_path-$tmp/bin:$PATH}" \
    "$BASH" "$tmp/scripts/${publisher##*/}" "$@" 2>"$tmp/err")" || status=$?
  err="$(<"$tmp/err")"
  calls="$(<"$STATE/calls")"
}
check() { # LABEL CONDITION
  if ! eval "$2"; then
    echo "FAIL $1: $2"
    printf '  status %s\n  stdout: %s\n  stderr: %s\n  calls: %s\n' "$status" "$out" "$err" "$calls"
    failures=$((failures + 1))
  fi
}
count() { grep -c "^$1" <<<"$calls" || true; }
verbs() { awk '{print $1 ($1 == "gh" ? "" : " " $2)}' <<<"$calls" | paste -s -d , -; }
succeeds() { # LABEL VERBS DIGEST [TAG]
  check "$1" '[[ $status == 0 ]]'
  check "$1" "[[ \$(verbs) == '$2' ]]"
  check "$1" "[[ \$out == '- \`$ref:${4:-1.2.3}\` \`$3\`' ]]"
}
# refuses LABEL MESSAGE PUSHES SIGNS: fails with MESSAGE, prints nothing for the summary
refuses() {
  check "$1" '[[ $status != 0 && -z $out ]]'
  check "$1" "[[ \$err == *'$2'* ]]"
  check "$1" "[[ \$(count 'helm push') == $3 && \$(count 'cosign sign') == $4 ]]"
}

# the verbs of the three ways through
new='gh,helm package,gh,gh,helm pull,helm push,cosign sign,cosign verify'
kept='gh,helm package,gh,gh,helm pull,cosign verify'
again='gh,helm package,gh,gh,helm pull,cosign verify,helm push,cosign sign,cosign verify'

# first publish: the release's own bytes are pushed, then signed and verified by digest
fixture
run
succeeds 'first publish' "$new" "$pushed"
check 'first publish: package' '[[ $calls == *"helm package charts/demo --dependency-update --destination "* ]]'
check 'first publish: bytes' 'cmp -s "$STATE/releases/demo-1.2.3/demo-1.2.3.tgz" "$STATE/registry/demo:1.2.3"'
check 'first publish: sidecar bytes' 'cmp -s "$STATE/releases/demo-1.2.3/demo-1.2.3.tgz.prov" "$STATE/registry/demo:1.2.3.prov"'
check 'first publish: request sidecar' '[[ $calls == *" --prov"* ]]'
check 'first publish: download' '[[ $calls == "gh release download demo-1.2.3 --repo Octo/charts-repo --pattern demo-1.2.3.tgz --dir "* ]]'
check 'first publish: push' '[[ $calls == *"/release/demo-1.2.3.tgz oci://ghcr.io/octo/charts"* ]]'
check 'first publish: sign by digest' 'grep -Fxq -- "$sign$pushed" <<<"$calls"'
check 'first publish: verify by digest and identity' 'grep -Fxq -- "$verify$pushed" <<<"$calls"'

# the same again: nothing to push or sign
run
succeeds 'published and signed' "$kept" "$pushed"

# there before this run and signed by this workflow
fixture
published
signed "$found"
run
succeeds 'found signed' "$kept" "$found"

# The same chart without a signature, from a failed run or from anyone else: its manifest may hold
# more than the chart, so it is replaced and only the pushed digest is signed.
fixture
published
run
succeeds 'published, unsigned' "$again" "$pushed"
check 'published, unsigned: verify what is there' 'grep -Fxq -- "$verify$found" <<<"$calls"'
check 'published, unsigned: push the release' '[[ $calls == *"/release/demo-1.2.3.tgz oci://ghcr.io/octo/charts"* ]]'
check 'published, unsigned: sign the push alone' '[[ $(grep "^cosign sign" <<<"$calls") == "$sign$pushed" ]]'
check 'published, unsigned: verify the push' '[[ $calls == *"$sign$pushed"$'\''\n'\''"$verify$pushed" ]]'

# a build part is + in the version and _ in the tag
fixture
chart_version 1.2.3+4
run
succeeds 'build part' "$new" "$pushed" 1.2.3_4
run
succeeds 'build part, again' "$kept" "$pushed" 1.2.3_4

# a tag with another chart is never pushed over, signed or not
fixture
echo 'other bytes' >"$STATE/registry/demo:1.2.3"
run
refuses 'other bytes' 'it is not overwritten' 0 0
check 'other bytes: untouched' '[[ $(<"$STATE/registry/demo:1.2.3") == "other bytes" ]]'
signed "$found"
run
refuses 'other bytes, signed' 'it is not overwritten' 0 0

# only the exact "not found" of this tag may lead to a push
for error in \
  'Error: failed to authorize: failed to fetch anonymous token: unexpected status from GET request to https://ghcr.io/token: 403 Forbidden' \
  'Error: failed to authorize: failed to fetch oauth token: unexpected status: 401 Unauthorized' \
  'Error: unexpected status from HEAD request to https://ghcr.io/v2/octo/charts/demo/manifests/1.2.3: 500 Internal Server Error' \
  'Error: failed to do request: Head "https://ghcr.io/v2/octo/charts/demo/manifests/1.2.3": dial tcp: lookup ghcr.io: no such host' \
  'Error: docker-credential-desktop: executable file not found in $PATH' \
  'Error: ghcr.io/octo/charts/demo:1.2.30: not found' \
  'Error: ghcr.io/octo/charts/other:1.2.3: not found' \
  'Error: ghcr.io/octo/charts/demo:1.2.3: not found, or access denied' \
  'not found' \
  ' '; do
  fixture
  export FAIL_PULL="$error"
  run
  refuses "pull error '$error'" 'cannot tell whether' 0 0
done

# no release archive, or one the index does not vouch for: the registry is not even asked
unasked() { # LABEL CHANGE MESSAGE
  fixture
  eval "$2"
  run
  refuses "$1" "$3" 0 0
  check "$1: no registry call" '[[ $(count helm) == 0 && $(count cosign) == 0 ]]'
}
unasked 'no release' 'rm -r "$STATE/releases/demo-1.2.3"' 'cannot download demo-1.2.3.tgz'
unasked 'release without the archive' 'rm "$STATE/releases/demo-1.2.3/demo-1.2.3.tgz"' 'cannot download demo-1.2.3.tgz'
unasked 'gh downloads nothing' 'export NO_ASSET=1' 'gave no demo-1.2.3.tgz'

other="$(printf 'b%.0s' {1..64})"
unasked 'version not in the index' 'write_index 1.2.2 "$other"' 'does not list demo 1.2.3'
unasked 'chart not in the index' 'echo "entries: {}" >index.yaml' 'does not list demo 1.2.3'
unasked 'other digest' 'write_index 1.2.3 "$other"' "the index lists $other"
unasked 'archive changed since it was indexed' 'echo more >>"$STATE/releases/demo-1.2.3/demo-1.2.3.tgz"' 'has SHA-256'
unasked 'other digest, published and signed' 'published; signed "$found"; write_index 1.2.3 "$other"' 'has SHA-256'
unasked 'no digest in the entry' 'write_index 1.2.3 ""' 'has no SHA-256 digest'
unasked 'short digest in the entry' 'write_index 1.2.3 abc' 'has no SHA-256 digest'
unasked 'number as digest' 'write_index 1.2.3 123' 'has no SHA-256 digest'
unasked 'no index' 'rm index.yaml' 'cannot be read'
unasked 'index is not YAML' 'echo "entries: [" >index.yaml' 'cannot be read'
unasked 'index without entries' 'echo "apiVersion: v1" >index.yaml' 'no entries mapping'
unasked 'index is not a mapping' 'echo "- demo" >index.yaml' 'no entries mapping'
unasked 'entries of the chart not a list' 'printf "%s\n" "entries:" "  demo: 1.2.3" >index.yaml' 'is not a list of releases'
unasked 'release not a mapping' 'printf "%s\n" "entries:" "  demo: [1.2.3]" >index.yaml' 'is not a list of releases'

# helm prints no digest, or no whole one: nothing is signed, not even a digest pulled before
for there in no yes; do
  for digest in none short; do
    fixture
    [[ $there == no ]] || published
    if [[ $digest == none ]]; then export NO_DIGEST=push; else export PUSHED=sha256:abc; fi
    run
    refuses "push digest $digest, tag there: $there" 'printed no digest' 1 0
    export PUSHED="$pushed"
  done
done
for digest in none short; do
  fixture
  published
  if [[ $digest == none ]]; then export NO_DIGEST=pull; else export FOUND=sha256:abc; fi
  run
  refuses "pull digest $digest" 'printed no digest' 0 0
  export FOUND="$found"
done

fixture
export EXTRA_DIGEST_VERB=push EXTRA_DIGEST="$pushed"
run
succeeds 'duplicate push digests' "$new" "$pushed"
export EXTRA_DIGEST_VERB=pull
run
succeeds 'duplicate pull digests' "$kept" "$pushed"
export EXTRA_DIGEST="sha256:$other"
run
refuses 'conflicting pull digests' 'conflicting digests' 0 0

fixture
published
export EXTRA_DIGEST_VERB=push EXTRA_DIGEST="sha256:$other"
run
refuses 'conflicting push digests after pull' 'conflicting digests' 1 0

proof_required() { # LABEL CHANGE MESSAGE
  fixture
  eval "$2"
  run
  refuses "$1" "$3" 0 0
  check "$1: no registry calls" '[[ $(count "helm pull") == 0 && $(count cosign) == 0 ]]'
}
proof_required 'unprovenanced new release' 'rm "$STATE/releases/demo-1.2.3/demo-1.2.3.tgz.prov"' \
  'has no demo-1.2.3.tgz.prov'
proof_required 'archive absent from release metadata' 'export ARCHIVE_DIGEST=""' \
  'has no valid asset digest for demo-1.2.3.tgz'
proof_required 'malformed published archive digest' 'export ARCHIVE_DIGEST="sha256:abc"' \
  'has no valid asset digest for demo-1.2.3.tgz'
proof_required 'archive differs from release metadata' 'export ARCHIVE_DIGEST="sha256:$other"' \
  'from gh is not the published one'
proof_required 'different published proof digest' 'export WRONG_ASSET_DIGEST=demo-1.2.3.tgz.prov' \
  'the demo-1.2.3.tgz.prov from gh is not the published one'
proof_required 'invalid Helm proof' 'export FAIL_PROOF=1' 'failed Helm provenance verification'

fixture
published
rm "$STATE/registry/demo:1.2.3.prov"
run
refuses 'unprovenanced existing tag' 'provenance differs' 0 0
echo unrelated >"$STATE/registry/demo:1.2.3.prov"
run
refuses 'mismatched existing proof' 'provenance differs' 0 0

fixture
printf '%s\n' 'apiVersion: v2' 'name: mcp-server' 'version: 0.7.0' >charts/demo/Chart.yaml
legacy_dir="$STATE/releases/mcp-server-0.7.0"
helm package charts/demo --destination "$legacy_dir" >/dev/null
legacy_digest="$(sha256 "$legacy_dir/mcp-server-0.7.0.tgz")"
printf '%s\n' 'entries:' '  mcp-server:' '  - version: 0.7.0' "    digest: $legacy_digest" >index.yaml
run
check 'legacy OCI publication' '[[ $status == 0 && $(count gh) == 1 && $(count "helm push") == 1 && $calls != *" --prov"* ]]'
echo changed >>"$legacy_dir/mcp-server-0.7.0.tgz"
run
refuses 'legacy archive must match index' 'has SHA-256' 0 0

# each failure, then a re-run that completes the work; a tag left unsigned is pushed again
for there in no yes; do
  first="$new"
  [[ $there == no ]] || first="$again"

  fixture
  [[ $there == no ]] || published
  export FAIL_PUSH=1
  run
  refuses "push fails, tag there: $there" 'helm push of' 1 0
  unset FAIL_PUSH
  run
  succeeds "re-run after a failed push, tag there: $there" "$first" "$pushed"

  fixture
  [[ $there == no ]] || published
  export FAIL_SIGN=1
  run
  refuses "sign fails, tag there: $there" 'cosign sign failed' 1 1
  unset FAIL_SIGN
  run
  succeeds "re-run after a failed sign, tag there: $there" "$again" "$pushed"

  fixture
  [[ $there == no ]] || published
  export FAIL_VERIFY=1
  run
  refuses "verify fails after signing, tag there: $there" 'does not verify after signing' 1 1
  check "verify fails after signing, tag there: $there" '[[ $calls == *"$sign$pushed"$'\''\n'\''"$verify$pushed" ]]'
  unset FAIL_VERIFY
  run
  succeeds "re-run after a failed verify, tag there: $there" "$kept" "$pushed"
done

# the index vouches for the archive, but it is not the chart here: the registry is not even asked
unmatched() { # LABEL CHANGE REASON [MESSAGE]
  fixture
  eval "$2"
  run
  refuses "$1" "${4:-demo-1.2.3.tgz cannot be matched to the chart in charts/demo}" 0 0
  check "$1: reason" "[[ \$err == *'$3'* && \$err == *'nothing was pushed or signed'* ]]"
  check "$1: no registry call" "[[ \$(verbs) == 'gh,helm package' ]]"
}
unmatched 'changed file' "tamper 'echo key: other >charts/demo/values.yaml'" 'the archives differ'
unmatched 'added file' "tamper 'echo extra >charts/demo/templates/extra.yaml'" 'the archives differ'
unmatched 'removed file' "tamper 'rm charts/demo/templates/cm.yaml'" 'the archives differ'
unmatched 'chart changed since its release' 'echo key: other >charts/demo/values.yaml' 'the archives differ'
unmatched 'changed file, published and signed' \
  "tamper 'echo key: other >charts/demo/values.yaml'; published; signed \"\$found\"" 'the archives differ'
unmatched 'unreadable archive' \
  'echo junk >"$STATE/releases/demo-1.2.3/demo-1.2.3.tgz"; write_index 1.2.3 "$(sha256 "$STATE/releases/demo-1.2.3/demo-1.2.3.tgz")"' \
  'cannot read an archive'
unmatched 'helm package fails' 'echo "key: [" >charts/demo/values.yaml' 'Error:' 'helm package of charts/demo failed'

# A chart built on a library chart in the same tree, its lock committed and its release built on both.
library_template() { # CONFIGMAP NAME
  printf '%s\n' '{{- define "common.cm" -}}' 'apiVersion: v1' 'kind: ConfigMap' "metadata: {name: $1}" \
    '{{- end }}' >charts/common/templates/_cm.tpl
}
add_library() {
  mkdir -p charts/common/templates
  printf '%s\n' 'apiVersion: v2' 'name: common' 'type: library' 'version: 0.1.0' >charts/common/Chart.yaml
  library_template x
  echo '{{ include "common.cm" . }}' >charts/demo/templates/cm.yaml
  printf '%s\n' 'dependencies:' '  - {name: common, version: 0.1.0, repository: "file://../common"}' \
    >>charts/demo/Chart.yaml
  "$REAL_HELM" dependency update --skip-refresh charts/demo >/dev/null
  release 1.2.3
}

# nothing built, as in a fresh checkout
fixture
add_library
rm -r charts/demo/charts
cp charts/demo/Chart.lock committed.lock
run
succeeds 'library dependency' "$new" "$pushed"
check 'library dependency: in the release' \
  '[[ $(tar -tzf "$STATE/releases/demo-1.2.3/demo-1.2.3.tgz") == *demo/charts/common/templates/_cm.tpl* ]]'
check 'library dependency: lock unchanged' 'cmp -s committed.lock charts/demo/Chart.lock'
# the library edited at the same version: the copy built before the edit must not hide it
unmatched 'library edited at the same version' 'add_library; library_template y' 'the archives differ'

# bad input: nothing is called
rejects() { # LABEL CHANGE MESSAGE [ARG...]
  local label="$1" change="$2" message="$3"
  shift 3
  fixture
  eval "$change"
  run "$@"
  unset repository run_path
  refuses "$label" "$message" 0 0
  check "$label: no calls" '[[ -z $calls ]]'
}
rejects 'one argument' ':' 'usage:' oci://ghcr.io/octo/charts
rejects 'no index argument' ':' 'usage:' oci://ghcr.io/octo/charts charts/demo
rejects 'four arguments' ':' 'usage:' oci://ghcr.io/octo/charts charts/demo index.yaml extra
rejects 'not an OCI remote' ':' 'usage:' https://ghcr.io/octo/charts charts/demo index.yaml
rejects 'empty OCI remote' ':' 'usage:' oci:// charts/demo index.yaml
rejects 'no repository' 'repository=' 'GITHUB_REPOSITORY is not set'
rejects 'no Chart.yaml' 'rm charts/demo/Chart.yaml' 'cannot be read'
rejects 'bad YAML' 'echo "name: [" >charts/demo/Chart.yaml' 'cannot be read'
rejects 'not a mapping' 'echo "- demo" >charts/demo/Chart.yaml' 'not a mapping'
rejects 'no version' 'echo "name: demo" >charts/demo/Chart.yaml' 'version nil'
rejects 'unsafe name' 'printf "%s\n" "name: \"de*o\"" "version: 1.2.3" >charts/demo/Chart.yaml' 'name "de*o" must'
rejects 'unsafe version' 'printf "%s\n" "name: demo" "version: \"1 2\"" >charts/demo/Chart.yaml' 'version "1 2" must'
mkdir "$tmp/no-tools"
rejects 'no tools' 'run_path="$tmp/no-tools"' 'helm not found'

if ((failures)); then
  echo "test-publish-chart-oci: ${failures} failed"
  exit 1
fi
echo "test-publish-chart-oci: all passed"
