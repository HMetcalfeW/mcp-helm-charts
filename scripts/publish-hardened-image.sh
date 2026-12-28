#!/usr/bin/env bash
# Publish images/<name> as <registry prefix>/<name>:<tag> and sign it with cosign, keyless.
# A tag that exists is never moved or signed: it must already carry this workflow's signature.
# Otherwise both platforms are built and pushed by digest, the image of each platform in that digest is
# tested, the digest is signed and verified, and the tag is added last, so that a failure leaves no tag
# and a re-run starts again. The platform that the machine does not have is tested under emulation,
# which needs QEMU set up.
# Prints Markdown for the run summary; everything else goes to stderr.
# Usage: scripts/publish-hardened-image.sh <registry prefix> <name>
# Reads GITHUB_REPOSITORY. HARDENED_IMAGE_SIGN=skip neither signs nor verifies, for a local registry.
# Needs a buildx builder that can push by digest (not the docker driver), docker logged in to the
# registry, jq, node and, to sign, cosign and the job's OIDC token.
set -euo pipefail

sbom_generator=docker/buildkit-syft-scanner:1.13.0@sha256:a190379321cf51fba8c284a1834555b55e7bf58d577d574db23370461defc430
platforms=linux/amd64,linux/arm64

fail() {
  echo "publish-hardened-image: $*" >&2
  exit 1
}
usage='usage: publish-hardened-image.sh <registry prefix> <name>'

(($# == 2)) || fail "$usage"
prefix="${1%/}"
name="$2"
[[ $prefix =~ ^[a-z0-9][a-z0-9.-]*(:[0-9]+)?(/[a-z0-9._-]+)*$ && $name =~ ^[a-z0-9][a-z0-9-]*$ ]] ||
  fail "$usage"
sign=1
case "${HARDENED_IMAGE_SIGN:-}" in
  '') ;;
  skip) sign= ;;
  *) fail 'HARDENED_IMAGE_SIGN must be skip or unset' ;;
esac
tools=(docker jq node)
if [[ -n $sign ]]; then
  [[ -n ${GITHUB_REPOSITORY:-} ]] || fail 'GITHUB_REPOSITORY is not set'
  tools+=(cosign)
fi
for tool in "${tools[@]}"; do
  command -v "$tool" >/dev/null 2>&1 || fail "$tool not found"
done

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
context="$script_dir/../images/$name"
[[ -f $context/Dockerfile && -f $context/tag ]] || fail "no image named $name in images/"
tag="$(<"$context/tag")"
[[ $tag =~ ^[0-9]+\.[0-9]+\.[0-9]+-r[1-9][0-9]*$ ]] || fail "images/$name/tag is not X.Y.Z-r<N>: $tag"
repository="$prefix/$name"
ref="$repository:$tag"

work="$(mktemp -d "${TMPDIR:-/tmp}/publish-hardened-image.XXXXXX")"
trap 'rm -rf "$work"' EXIT

# Set $found to the digest of the tag, or to nothing if the registry says the tag is not there. Any
# other error stops here: it is no proof that the tag is missing.
read_tag() {
  local status=0
  # buildx prints its usual listing for --format '{{.Manifest.Digest}}', so the digest is read from JSON
  found="$(docker buildx imagetools inspect --format '{{json .Manifest}}' "$ref" 2>"$work/inspect")" ||
    status=$?
  if ((status == 0)); then
    found="$(jq -r '.digest // empty' <<<"$found")" || fail "cannot read the manifest of $ref"
    [[ $found =~ ^sha256:[0-9a-f]{64}$ ]] || fail "the registry gave no digest for $ref: $found"
  elif grep -Fxq "ERROR: $ref: not found" "$work/inspect"; then
    found=
  else
    cat "$work/inspect" >&2
    fail "cannot tell whether $ref exists (imagetools inspect exited $status)"
  fi
}
verify() { # DIGEST
  cosign verify \
    --certificate-identity "https://github.com/$GITHUB_REPOSITORY/.github/workflows/publish-hardened-images.yaml@refs/heads/main" \
    --certificate-oidc-issuer https://token.actions.githubusercontent.com \
    "$repository@$1" >/dev/null
}
summary() { # DIGEST NOTE
  # shellcheck disable=SC2016 # the backticks are Markdown
  printf -- '- `%s` `%s`%s\n' "$ref" "$1" "$2"
}

read_tag
if [[ -n $found ]]; then
  if [[ -n $sign ]]; then
    verify "$found" || fail "$ref exists, but no signature of this workflow on $found verifies. Re-run" \
      "first, in case of a network fault; only if it fails again, raise r<N> in images/$name/tag. An" \
      "image is not signed after the fact"
  fi
  summary "$found" ' was already published'
  exit 0
fi

untagged="$ref was not tagged"
docker buildx build --platform "$platforms" \
  --sbom="generator=$sbom_generator" --provenance=mode=max \
  --output "type=image,name=$repository,push-by-digest=true,name-canonical=true,push=true" \
  --metadata-file "$work/metadata.json" "$context" >&2 ||
  fail "the build or its push failed; $untagged"
digest="$(jq -r '."containerimage.digest" // empty' "$work/metadata.json")" ||
  fail "cannot read the build's metadata; $untagged"
[[ $digest =~ ^sha256:[0-9a-f]{64}$ ]] || fail "the build gave no digest; $untagged"

# Each platform is tested by the digest of its own image in the pushed index, so that the test of one
# cannot stand for the other. The attestations in the index are not images.
docker buildx imagetools inspect --raw "$repository@$digest" >"$work/index.json" ||
  fail "cannot read the manifest of $repository@$digest; $untagged"
images=()
for platform in ${platforms//,/ }; do
  image="$(jq -r --arg os "${platform%/*}" --arg arch "${platform#*/}" '[.manifests[]?
    | select(.platform.os == $os and .platform.architecture == $arch)
    | select(.annotations["vnd.docker.reference.type"] != "attestation-manifest") | .digest] | join(" ")' \
    "$work/index.json")" || fail "cannot read the manifest of $repository@$digest; $untagged"
  [[ $image =~ ^sha256:[0-9a-f]{64}$ ]] ||
    fail "$repository@$digest does not have one $platform image: ${image:-none}; $untagged"
  images+=("$platform $repository@$image")
done
for image in "${images[@]}"; do
  platform="${image% *}"
  image="${image#* }"
  "$script_dir/test-hardened-image.sh" "$name" "$image" "$platform" >&2 ||
    fail "$image, the $platform image, failed its test; $untagged"
done

# Only the digest that this run built is signed.
note=' (not signed)'
if [[ -n $sign ]]; then
  cosign sign --yes "$repository@$digest" >&2 || fail "cosign sign failed for $repository@$digest; $untagged"
  verify "$digest" || fail "$repository@$digest does not verify after signing; $untagged"
  note=
fi

# The build and test take minutes: a tag made in the meantime is not moved.
read_tag
[[ -z $found ]] || fail "$ref appeared during this run, on $found; it was not moved"
docker buildx imagetools create --tag "$ref" "$repository@$digest" >&2 || fail "cannot add the tag $ref"
read_tag
[[ $found == "$digest" ]] || fail "$ref gives ${found:-nothing}, not the tested $digest"
summary "$digest" "$note"
