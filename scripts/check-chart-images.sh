#!/usr/bin/env bash
# Check every image the charts pin, as list-chart-images.sh lists them, each image once however many
# charts list it. One that fails does not stop the others: each is named and the run fails at the end.
#   scan: Trivy finds no CRITICAL vulnerability with a fix in the image at the pinned digest, apart from
#         those that .github/image-scan-exceptions.yaml excepts. The HIGH and CRITICAL ones with a fix are
#         printed first, excepted ones too, and decide nothing: the images are upstream's, so a fixed
#         package often has no image to move to.
#   pins: the registry still gives the pinned digest for the tag.
# Usage: scripts/check-chart-images.sh <scan|pins> [CHARTS]   (CHARTS defaults to ./charts)
# scan reads the exceptions from the current directory, the root of the repository.
# scan needs trivy; pins needs docker, with buildx, and jq. Both need ruby.
set -euo pipefail

usage='usage: check-chart-images.sh <scan|pins> [CHARTS]'
exceptions=.github/image-scan-exceptions.yaml

fail() {
  echo "check-chart-images: $*" >&2
  exit 1
}
# GitHub shows such a line as an error of the run
error() { echo "::error::$*"; }

# Trivy ignores a key it does not know, and applies an entry without paths to every path and one without
# expired_at for ever. So the file is checked here before Trivy reads it.
check_exceptions() {
  ruby -Eutf-8:utf-8 -ryaml -rdate - "$exceptions" <<'RUBY'
# encoding: utf-8
file = ARGV.fetch(0)
refuse = ->(why) { abort "check-chart-images: #{file}: #{why}" }
text = ->(value) { value.is_a?(String) && !value.strip.empty? }
refuse.call('not found') unless File.file?(file)
begin
  document = YAML.safe_load(File.read(file), permitted_classes: [Date])
rescue ArgumentError, Psych::Exception => e
  refuse.call("cannot be read as YAML: #{e.message}")
end
# an empty file, or one with only comments, excepts nothing
document = { 'vulnerabilities' => [] } if document.nil? || document == false
unless document.is_a?(Hash) && document.keys == ['vulnerabilities'] && document['vulnerabilities'].is_a?(Array)
  refuse.call('must hold vulnerabilities, a list, and nothing else')
end

document['vulnerabilities'].each do |entry|
  refuse.call("entry #{entry.inspect} is not a mapping") unless entry.is_a?(Hash)
  id, paths, statement, expiry = entry.values_at('id', 'paths', 'statement', 'expired_at')
  refuse.call("entry #{entry.inspect} lacks an id") unless text.call(id)
  refuse.call("#{id} lacks paths") unless paths.is_a?(Array) && !paths.empty? && paths.all?(&text)
  refuse.call("#{id} has a path with a wildcard") if paths.any? { |path| path =~ /[*?\[{\\]/ }
  refuse.call("#{id} lacks a statement") unless text.call(statement)
  refuse.call("#{id} lacks an expired_at date (yyyy-mm-dd)") unless expiry.instance_of?(Date)
  refuse.call("#{id} expires on #{expiry}, more than 90 days ahead") if expiry > Time.now.utc.to_date + 90
end
RUBY
}

scan() { # REPOSITORY:TAG@DIGEST
  local tagged="${1%@*}" listed=0 found=0 image
  # by digest and without the tag: the image the chart runs, wherever the tag is now
  image="${tagged%:*}@${1#*@}"
  local query=(trivy image --image-src remote --scanners vuln --ignore-unfixed)
  # 3 sets a finding apart from a Trivy that fails, which exits 1
  local decision=("${query[@]}" --severity CRITICAL --ignorefile "$exceptions" --exit-code 3)
  echo "::group::$1"
  echo 'HIGH and CRITICAL with a fix, excepted ones too:'
  # an empty --ignorefile also keeps Trivy from reading ./.trivyignore
  "${query[@]}" --severity HIGH,CRITICAL --ignorefile '' "$image" || listed=$?
  echo 'CRITICAL with a fix and no exception:'
  "${decision[@]}" "$image" || found=$?
  echo "::endgroup::"
  if ((found == 3)); then
    error "$1 has a CRITICAL vulnerability with a fix and no exception; show it with: ${decision[*]} $image"
  fi
  if ((listed != 0 || (found != 0 && found != 3))); then
    error "$1: Trivy failed; see its output with: ${decision[*]} $image"
    return 1
  fi
  ((found == 0))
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
[[ $1 != scan ]] || check_exceptions || exit 1

status=0
# the lister allows no space or glob character in an image
for ref in $refs; do
  if [[ $1 == scan ]]; then scan "$ref"; else pins "$ref"; fi || status=1
done
exit "$status"
