#!/usr/bin/env bash
# Tests for scripts/publish-hardened-image.sh, with stub docker, cosign and image test; jq is the
# real one. PUBLISHER=/path runs them against another copy.
# shellcheck disable=SC2016 # stub bodies are literal, and each case's change is eval'd inside its fixture
# shellcheck disable=SC2034 # some variables are read only by eval'd conditions
set -euo pipefail

publisher="${PUBLISHER:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/publish-hardened-image.sh}"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/publish-image-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
failures=0
for tool in jq node; do
  command -v "$tool" >/dev/null 2>&1 || { echo "test-publish-hardened-image: $tool not found" >&2; exit 1; }
done

export STATE="$tmp/state"
# the digest the build makes, those of the images and attestations in it, and one of a tag that this
# run did not make
digest_of() { printf 'sha256:'; printf "$1%.0s" {1..64}; }
built="$(digest_of c)" other="$(digest_of a)"
amd64="$(digest_of 1)" arm64="$(digest_of 2)"
export BUILT="$built" OTHER="$other"
attested_amd64="$(digest_of 3)" attested_arm64="$(digest_of 4)"
ref=ghcr.io/octo/images/demo:1.2.3-r1
repository="${ref%:*}"
verify="cosign verify --certificate-identity https://github.com/Octo/charts-repo/.github/workflows/publish-hardened-images.yaml@refs/heads/main \
--certificate-oidc-issuer https://token.actions.githubusercontent.com $repository@"
sign="cosign sign --yes $repository@"

# The stubs log each call to $STATE/calls. $STATE/tag holds the digest of the tag, once there is one,
# and $STATE/signed the signed references. $STATE/index.json holds the manifest of the pushed digest.
# The FAIL_* and other variables break them.
mkdir -p "$tmp/bin" "$tmp/root/scripts" "$tmp/root/images/demo"
cp "$publisher" "$tmp/root/scripts/publish-hardened-image.sh"
echo 'FROM scratch' >"$tmp/root/images/demo/Dockerfile"
stub() { # PATH NAME, body on stdin
  {
    printf '%s\n' '#!/usr/bin/env bash' 'set -euo pipefail' "printf '%s\\n' \"$2 \$*\" >>\"\$STATE/calls\""
    cat
  } >"$1"
  chmod +x "$1"
}
stub "$tmp/bin/docker" docker <<'STUB'
case "$2 $3" in
  'imagetools inspect') # buildx imagetools inspect --raw REF, or --format F REF
    if [[ $4 == --raw ]]; then
      [[ -z ${FAIL_RAW:-} && $5 == *"@$BUILT" ]] || { echo "ERROR: $5: not found" >&2; exit 1; }
      cat "$STATE/index.json"
      exit 0
    fi
    if [[ -n ${FAIL_INSPECT:-} ]]; then
      printf '%s\n' "$FAIL_INSPECT" >&2
      exit 1
    fi
    if [[ ! -f $STATE/tag ]]; then
      echo "ERROR: $6: not found" >&2
      exit 1
    fi
    # like buildx 0.26, only the json template gives something to read
    if [[ $5 == '{{json .Manifest}}' ]]; then
      printf '{"mediaType": "application/vnd.oci.image.index.v1+json", "digest": "%s"}\n' "$(<"$STATE/tag")"
    else
      printf 'Name:      %s\nDigest:    %s\n' "$6" "$(<"$STATE/tag")"
    fi
    ;;
  'imagetools create') # buildx imagetools create --tag REF SOURCE
    echo 'noise on stdout'
    [[ -z ${FAIL_TAG:-} ]] || exit 1
    echo "${TAG_DIGEST:-${6##*@}}" >"$STATE/tag"
    ;;
  *) # buildx build ... --metadata-file FILE CONTEXT
    echo 'noise on stdout'
    [[ -z ${FAIL_BUILD:-} ]] || exit 1
    while [[ $1 != --metadata-file ]]; do shift; done
    if [[ -n ${NO_DIGEST:-} ]]; then
      echo '{}' >"$2"
    else
      printf '{"containerimage.digest": "%s"}\n' "$BUILT" >"$2"
    fi
    ;;
esac
STUB
stub "$tmp/bin/cosign" cosign <<'STUB'
case "$1" in
  verify) # ... REF
    echo 'noise on stdout'
    if [[ -n ${FAIL_VERIFY:-} ]] || ! grep -Fxq -- "${!#}" "$STATE/signed" 2>/dev/null; then
      echo 'Error: no signatures found' >&2
      exit 10
    fi
    ;;
  sign) # --yes REF
    echo 'noise on stdout'
    [[ -z ${FAIL_SIGN:-} ]] || exit 1
    echo "$3" >>"$STATE/signed"
    ;;
esac
STUB
stub "$tmp/root/scripts/test-hardened-image.sh" test <<'STUB'
echo 'noise on stdout'
[[ -z ${APPEARS:-} ]] || echo "$OTHER" >"$STATE/tag"
[[ ${FAIL_TEST:-} != "$3" ]] # NAME REF PLATFORM
STUB

# The index as buildx writes it: an image for each platform, and an attestation for each image.
entry() { # DIGEST OS ARCH [ATTESTED]
  local note=''
  [[ -z ${4:-} ]] ||
    note=",\"annotations\":{\"vnd.docker.reference.digest\":\"$4\",\"vnd.docker.reference.type\":\"attestation-manifest\"}"
  printf '{"mediaType":"application/vnd.oci.image.manifest.v1+json","digest":"%s","size":1,"platform":{"architecture":"%s","os":"%s"}%s}' \
    "$1" "$3" "$2" "$note"
}
index() { # ENTRY...
  local IFS=,
  printf '{"schemaVersion":2,"mediaType":"application/vnd.oci.image.index.v1+json","manifests":[%s]}\n' "$*" \
    >"$STATE/index.json"
}
amd64_entry="$(entry "$amd64" linux amd64)"
arm64_entry="$(entry "$arm64" linux arm64)"
attest_amd64="$(entry "$attested_amd64" unknown unknown "$amd64")"
attest_arm64="$(entry "$attested_arm64" unknown unknown "$arm64")"

# fixture: images/demo at 1.2.3-r1, nothing in the registry
fixture() {
  cd "$tmp"
  rm -rf "$STATE"
  mkdir "$STATE"
  echo 1.2.3-r1 >root/images/demo/tag
  : >"$STATE/calls"
  index "$amd64_entry" "$arm64_entry" "$attest_amd64" "$attest_arm64"
  unset FAIL_RAW FAIL_INSPECT FAIL_BUILD NO_DIGEST FAIL_TEST FAIL_SIGN FAIL_VERIFY FAIL_TAG TAG_DIGEST APPEARS
  unset HARDENED_IMAGE_SIGN
  repo_var=Octo/charts-repo
  run_path="$tmp/bin:$PATH"
}
tagged() { echo "$1" >"$STATE/tag"; }              # DIGEST
signed() { echo "$repository@$1" >>"$STATE/signed"; } # DIGEST

# run [ARG...]: run the publisher, keeping its status, stdout, stderr and calls
run() {
  (($#)) || set -- ghcr.io/octo/images demo
  : >"$STATE/calls"
  status=0
  out="$(GITHUB_REPOSITORY="$repo_var" PATH="$run_path" \
    "$BASH" "$tmp/root/scripts/publish-hardened-image.sh" "$@" 2>"$tmp/err")" || status=$?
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
verbs() {
  awk '$1 == "docker" { print ($3 == "build" ? "build" : $5 == "--raw" ? "raw" : $4); next }
    $1 == "cosign" { print $2; next }
    { print $1 }' <<<"$calls" | paste -s -d , -
}
count() { grep -c "^$1" <<<"$calls" || true; }
tag_now() { cat "$STATE/tag" 2>/dev/null || echo none; }
succeeds() { # LABEL VERBS DIGEST NOTE
  check "$1" '[[ $status == 0 ]]'
  check "$1" "[[ \$(verbs) == '$2' ]]"
  check "$1" "[[ \$out == '- \`$ref\` \`$3\`$4' ]]"
}
# refuses LABEL MESSAGE VERBS TAG: fails with MESSAGE, prints nothing for the summary, leaves TAG
refuses() {
  check "$1" '[[ $status != 0 && -z $out ]]'
  check "$1" "[[ \$err == *'$2'* ]]"
  check "$1" "[[ \$(verbs) == '$3' ]]"
  check "$1: tag" "[[ \$(tag_now) == '$4' ]]"
}

# tag missing: build, read the index, test both platforms, sign, verify, and the tag last
new='inspect,build,raw,test,test,sign,verify,inspect,create,inspect'
fixture
run
succeeds 'first publish' "$new" "$built" ''
check 'first publish: tag' '[[ $(tag_now) == "$built" ]]'
for part in '--platform linux/amd64,linux/arm64 ' '--provenance=mode=max ' \
  "--output type=image,name=$repository,push-by-digest=true,name-canonical=true,push=true "; do
  check "first publish: build $part" '[[ $(grep "^docker buildx build" <<<"$calls") == *"$part"* ]]'
done
check 'first publish: SBOM generator pinned by digest' \
  '[[ $calls =~ --sbom=generator=docker/buildkit-syft-scanner:[0-9.]+@sha256:[0-9a-f]{64}\  ]]'
check 'first publish: context' '[[ $(grep "^docker buildx build" <<<"$calls") == */images/demo ]]'
check 'first publish: read the index of the digest' \
  'grep -Fxq -- "docker buildx imagetools inspect --raw $repository@$built" <<<"$calls"'
tests="$(printf 'test demo %s %s\n' "$repository@$amd64" linux/amd64 "$repository@$arm64" linux/arm64)"
check 'first publish: test each platform by its own digest, and nothing else' \
  '[[ $(grep "^test " <<<"$calls") == "$tests" ]]'
check 'first publish: sign by digest' 'grep -Fxq -- "$sign$built" <<<"$calls"'
check 'first publish: verify digest and identity' 'grep -Fxq -- "$verify$built" <<<"$calls"'
check 'first publish: tag the digest' \
  'grep -Fxq -- "docker buildx imagetools create --tag $ref $repository@$built" <<<"$calls"'

# the tag exists with this workflow's signature: nothing is built, signed or moved
run
succeeds 'published and signed' 'inspect,verify' "$built" ' was already published'
fixture
tagged "$other"
signed "$other"
run
succeeds 'found signed' 'inspect,verify' "$other" ' was already published'
check 'found signed: verify what the tag gives' 'grep -Fxq -- "$verify$other" <<<"$calls"'

# the tag exists without it: fail, and sign nothing
fixture
tagged "$other"
run
refuses 'found unsigned' 'raise r<N>' 'inspect,verify' "$other"
check 'found unsigned: re-run first' \
  '[[ $err == *"Re-run first, in case of a network fault; only if it fails again, raise r<N>"* ]]'
fixture
tagged "$other"
signed "$built" # another digest's signature does not count
run
refuses 'found with another signature' 'raise r<N>' 'inspect,verify' "$other"

# a registry error is never a missing tag
for error in \
  'ERROR: failed to authorize: failed to fetch oauth token: unexpected status from POST request to https://ghcr.io/token: 403 Forbidden' \
  'ERROR: unexpected status from HEAD request to https://ghcr.io/v2/octo/images/demo/manifests/1.2.3-r1: 401 Unauthorized' \
  'ERROR: unexpected status from HEAD request to https://ghcr.io/v2/octo/images/demo/manifests/1.2.3-r1: 500 Internal Server Error' \
  'ERROR: failed to do request: Head "https://ghcr.io/v2/": dial tcp: lookup ghcr.io: no such host' \
  'ERROR: error getting credentials: docker-credential-desktop: not found' \
  'ERROR: ghcr.io/octo/images/demo:1.2.3-r10: not found' \
  'ERROR: ghcr.io/octo/images/other:1.2.3-r1: not found' \
  "ERROR: $ref: not found, or access denied" \
  'not found' \
  ' '; do
  fixture
  export FAIL_INSPECT="$error"
  run
  refuses "inspect error '$error'" 'cannot tell whether' 'inspect' none
done
fixture
tagged 'sha256:abc'
run
refuses 'short digest of the tag' 'no digest for' 'inspect' 'sha256:abc'

# every failure before the tag leaves none, and a re-run starts again
stops() { # LABEL BREAK MESSAGE VERBS
  fixture
  export "${2?}"
  run
  refuses "$1" "$3" "$4" none
  check "$1: says so" '[[ $err == *"$ref was not tagged"* ]]'
  unset "${2%%=*}"
  run
  succeeds "re-run after $1" "$new" "$built" ''
}
stops 'build failure' FAIL_BUILD=1 'the build or its push failed' 'inspect,build'
stops 'no digest from the build' NO_DIGEST=1 'the build gave no digest' 'inspect,build'
stops 'amd64 test failure' FAIL_TEST=linux/amd64 'the linux/amd64 image, failed its test' 'inspect,build,raw,test'
stops 'arm64 test failure' FAIL_TEST=linux/arm64 'the linux/arm64 image, failed its test' \
  'inspect,build,raw,test,test'
stops 'unreadable index' FAIL_RAW=1 'cannot read the manifest of' 'inspect,build,raw'
tested='inspect,build,raw,test,test'
stops 'signing failure' FAIL_SIGN=1 'cosign sign failed' "$tested,sign"
stops 'verification failure' FAIL_VERIFY=1 'does not verify after signing' "$tested,sign,verify"

# a platform that fails its test leaves nothing signed
for platform in linux/amd64 linux/arm64; do
  fixture
  export FAIL_TEST="$platform"
  run
  check "$platform failure: nothing signed" '[[ ! -e $STATE/signed && $(count "cosign ") == 0 && $(tag_now) == none ]]'
done

# an index without exactly one image of each platform: nothing is tested, signed or tagged
index_lacks() { # LABEL PLATFORM ENTRY...
  local label="$1" platform="$2"
  shift 2
  fixture
  index "$@"
  run
  refuses "$label" "does not have one $platform image" 'inspect,build,raw' none
}
index_lacks 'no arm64 in the index' linux/arm64 "$amd64_entry" "$attest_amd64" "$attest_arm64"
index_lacks 'no amd64 in the index' linux/amd64 "$arm64_entry" "$attest_amd64" "$attest_arm64"
index_lacks 'an arm64 of another system' linux/arm64 "$amd64_entry" "$(entry "$arm64" windows arm64)"
index_lacks 'only an attestation for arm64' linux/arm64 "$amd64_entry" "$(entry "$arm64" linux arm64 "$amd64")"
index_lacks 'two arm64 images' linux/arm64 "$amd64_entry" "$arm64_entry" "$(entry "$other" linux arm64)"
index_lacks 'a short digest in the index' linux/arm64 "$amd64_entry" "$(entry sha256:abc linux arm64)"
index_lacks 'an image, not an index' linux/amd64

fixture
export FAIL_TAG=1
run
refuses 'tagging fails' 'cannot add the tag' "$tested,sign,verify,inspect,create" none

fixture
export APPEARS=1
run
refuses 'tag appears during the run' 'was not moved' "$tested,sign,verify,inspect" "$other"

fixture
export TAG_DIGEST="$other"
run
refuses 'digest differs after tagging' "not the tested $built" "$new" "$other"
unset TAG_DIGEST
run
refuses 're-run on a tag that differs' 'raise r<N>' 'inspect,verify' "$other"

# HARDENED_IMAGE_SIGN=skip neither signs nor verifies, and needs no cosign or repository
fixture
export HARDENED_IMAGE_SIGN=skip
repo_var=
run
succeeds 'skip signing' "$tested,inspect,create,inspect" "$built" ' (not signed)'
run
succeeds 'skip signing, tag there' 'inspect' "$built" ' was already published'
fixture
export HARDENED_IMAGE_SIGN=skip FAIL_TEST=linux/arm64
run
refuses 'skip signing, test failure' 'failed its test' "$tested" none

# a registry with a port, and a trailing slash
fixture
run 127.0.0.1:5000/images/ demo
check 'local prefix' '[[ $status == 0 && $out == "- \`127.0.0.1:5000/images/demo:1.2.3-r1\`"* ]]'

# bad input: nothing is called
rejects() { # LABEL CHANGE MESSAGE [ARG...]
  local label="$1" change="$2" message="$3"
  shift 3
  fixture
  eval "$change"
  run "$@"
  check "$label" '[[ $status != 0 && -z $out && -z $calls ]]'
  check "$label" "[[ \$err == *'$message'* ]]"
}
rejects 'one argument' ':' 'usage:' ghcr.io/octo/images
rejects 'three arguments' ':' 'usage:' ghcr.io/octo/images demo extra
rejects 'empty prefix' ':' 'usage:' '' demo
rejects 'prefix with a scheme' ':' 'usage:' oci://ghcr.io/octo/images demo
rejects 'upper case prefix' ':' 'usage:' ghcr.io/Octo/images demo
rejects 'option as prefix' ':' 'usage:' --help demo
rejects 'name with a path' ':' 'usage:' ghcr.io/octo/images ../demo
rejects 'unknown image' ':' 'no image named nothing' ghcr.io/octo/images nothing
rejects 'bad tag file' 'echo latest >root/images/demo/tag' 'is not X.Y.Z-r<N>'
rejects 'two tags' 'printf "1.2.3-r1\n1.2.3-r2\n" >root/images/demo/tag' 'is not X.Y.Z-r<N>'
rejects 'other signing setting' 'export HARDENED_IMAGE_SIGN=no' 'must be skip or unset'
rejects 'no repository' 'repo_var=' 'GITHUB_REPOSITORY is not set'
mkdir "$tmp/no-tools"
rejects 'no tools' 'run_path="$tmp/no-tools"' 'docker not found'

if ((failures)); then
  echo "test-publish-hardened-image: ${failures} failed"
  exit 1
fi
echo "test-publish-hardened-image: all passed"
