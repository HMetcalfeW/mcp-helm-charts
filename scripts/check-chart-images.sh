#!/usr/bin/env bash
# Check every image the charts pin, as list-chart-images.sh lists them, each image once however many
# charts list it. One that fails does not stop the others: each is named and the run fails at the end.
#   scan: Trivy finds no CRITICAL vulnerability with a fix in the image at the pinned digest, apart from
#         those that .github/image-scan-exceptions.yaml excepts for that <repository>:<tag>. An entry for an
#         image no chart pins excepts nothing, with a warning. The HIGH and CRITICAL ones with a fix are
#         printed first, excepted ones too, and decide nothing: the images hold software that upstream
#         projects build, so a fixed package often has no image to move to.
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
# expired_at for ever. So the file is checked here before Trivy reads it. Nor can Trivy tie an entry to an
# image, so each image gets a file of its own: DIR/<n>.yaml holds the entries for the nth REF, counted
# from 0. Trivy reads such a file as YAML only if its name says so.
check_exceptions() { # DIR REF...
  ruby -Eutf-8:utf-8 -ryaml -rdate - "$exceptions" "$@" <<'RUBY'
# encoding: utf-8
file, dir, *refs = ARGV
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

# <repository>:<tag> as the lister allows it, so no digest and no wildcard
tagged = %r{\A[A-Za-z0-9][A-Za-z0-9._/-]*(:[0-9]+/[A-Za-z0-9._/-]+)?:\w[\w.-]*\z}
entries = document['vulnerabilities']
entries.each do |entry|
  refuse.call("entry #{entry.inspect} is not a mapping") unless entry.is_a?(Hash)
  id, image, paths, statement, expiry = entry.values_at('id', 'image', 'paths', 'statement', 'expired_at')
  refuse.call("entry #{entry.inspect} lacks an id") unless text.call(id)
  unless image.is_a?(String) && image =~ tagged
    refuse.call("#{id} lacks an image, as <repository>:<tag> without a digest or wildcard")
  end
  refuse.call("#{id} lacks paths") unless paths.is_a?(Array) && !paths.empty? && paths.all?(&text)
  refuse.call("#{id} has a path with a wildcard") if paths.any? { |path| path =~ /[*?\[{\\]/ }
  refuse.call("#{id} lacks a statement") unless text.call(statement)
  refuse.call("#{id} lacks an expired_at date (yyyy-mm-dd)") unless expiry.instance_of?(Date)
  refuse.call("#{id} expires on #{expiry}, more than 90 days ahead") if expiry > Time.now.utc.to_date + 90
end

pinned = refs.map { |ref| ref.split('@').first }
entries.reject { |entry| pinned.include?(entry['image']) }.each do |entry|
  puts "::warning::#{file}: #{entry['id']} is for #{entry['image']}, which no chart pins, so it excepts nothing"
end
pinned.each_with_index do |image, number|
  own = entries.select { |entry| entry['image'] == image }
  File.write("#{dir}/#{number}.yaml", { 'vulnerabilities' => own }.to_yaml)
end
RUBY
}

scan() { # REPOSITORY:TAG@DIGEST EXCEPTIONS
  local tagged="${1%@*}" listed=0 found=0 image
  # by digest and without the tag: the image the chart runs, wherever the tag is now
  image="${tagged%:*}@${1#*@}"
  local query=(trivy image --image-src remote --scanners vuln --ignore-unfixed)
  # 3 sets a finding apart from a Trivy that fails, which exits 1
  local decision=("${query[@]}" --severity CRITICAL --ignorefile "$2" --exit-code 3)
  # What an error suggests. $2 is gone by the time anyone pastes it, so it shows excepted ones too; and the
  # empty argument is typed out, because an array joined into a line loses it.
  local suggested="${query[*]} --severity CRITICAL --ignorefile '' $image"
  echo "::group::$1"
  echo 'HIGH and CRITICAL with a fix, excepted ones too:'
  # an empty --ignorefile also keeps Trivy from reading ./.trivyignore
  "${query[@]}" --severity HIGH,CRITICAL --ignorefile '' "$image" || listed=$?
  echo 'CRITICAL with a fix and no exception:'
  "${decision[@]}" "$image" || found=$?
  echo "::endgroup::"
  if ((found == 3)); then
    error "$1 has a CRITICAL vulnerability with a fix and no exception; show each CRITICAL one with a fix," \
      "excepted ones too, with: $suggested"
  fi
  if ((listed != 0 || (found != 0 && found != 3))); then
    error "$1: Trivy failed; see its output with: $suggested"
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
if [[ $1 == scan ]]; then
  work="$(mktemp -d "${TMPDIR:-/tmp}/check-chart-images.XXXXXX")"
  trap 'rm -rf "$work"' EXIT
  # without this, an interrupt that Trivy handles itself would go on to the next image
  trap 'exit 1' HUP INT TERM
  # shellcheck disable=SC2086 # the lister allows no space or glob character in an image
  check_exceptions "$work" $refs || exit 1
fi

status=0 number=0
# the lister allows no space or glob character in an image
for ref in $refs; do
  if [[ $1 == scan ]]; then scan "$ref" "$work/$number.yaml"; else pins "$ref"; fi || status=1
  number=$((number + 1))
done
exit "$status"
