#!/usr/bin/env bash
# Check every image the charts pin, as list-chart-images.sh lists them, each image once however many
# charts list it. One that fails does not stop the others: each is named and the run fails at the end.
#   scan: Trivy finds no HIGH or CRITICAL vulnerability with a fix in the image at the pinned digest.
#   pins: the registry still gives the pinned digest for the tag.
# Usage: scripts/check-chart-images.sh <scan|pins> [CHARTS]   (CHARTS defaults to ./charts)
# scan needs trivy; pins needs docker, with buildx, and jq. Both need ruby.
set -euo pipefail

usage='usage: check-chart-images.sh <scan|pins> [CHARTS]'

fail() {
  echo "check-chart-images: $*" >&2
  exit 1
}
# GitHub shows such a line as an error of the run
error() { echo "::error::$*"; }

scan() { # REPOSITORY:TAG@DIGEST
  local tagged="${1%@*}" status=0
  echo "::group::$1"
  # by digest and without the tag: the image the chart runs, wherever the tag is now
  trivy image --image-src remote --scanners vuln --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 \
    "${tagged%:*}@${1#*@}" || status=1
  echo "::endgroup::"
  ((status == 0)) || error "$1 failed the scan"
  return "$status"
}

pins() { # REPOSITORY:TAG@DIGEST
  local tagged="${1%@*}" pinned="${1#*@}" digest
  # an answer without a digest (jq prints null) is a failed lookup, not a tag that moved
  if ! digest="$(docker buildx imagetools inspect "$tagged" --format '{{json .Manifest}}' | jq -r .digest)" ||
    [[ ! $digest =~ ^sha256:[0-9a-f]{64}$ ]]; then
    error "$tagged: the registry lookup failed"
    return 1
  fi
  if [[ $digest != "$pinned" ]]; then
    error "$tagged is now $digest, not the pinned $pinned"
    return 1
  fi
  echo "$tagged is still $pinned"
}

(($# == 1 || $# == 2)) || fail "$usage"
case "$1" in
  scan) tools=(trivy) ;;
  pins) tools=(docker jq) ;;
  *) fail "$usage" ;;
esac
for tool in "${tools[@]}"; do
  command -v "$tool" >/dev/null 2>&1 || fail "$tool not found"
done

listed="$("$(dirname "${BASH_SOURCE[0]}")/list-chart-images.sh" "${@:2}")" || fail 'the images cannot be listed'
refs="$(awk '{print $3}' <<<"$listed" | sort -u)"
# checking nothing must not pass
[[ -n $refs ]] || fail 'no image to check'

status=0
# the lister allows no space or glob character in an image
for ref in $refs; do
  if [[ $1 == scan ]]; then scan "$ref"; else pins "$ref"; fi || status=1
done
exit "$status"
