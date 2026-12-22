#!/usr/bin/env bash
#
# check-presets.sh — Lint and render every chart preset, and check that its images are pinned.
#
# A preset is a values file at <CHARTS>/<chart>/presets/<server>.yaml. chart-testing does not
# look at presets, so this is the only check they get. Each one must be a real file, named in
# lowercase letters, digits and hyphens, holding one plain YAML document: UTF-8, no control or
# invisible characters except tab, LF and CRLF, no line starting with `---`, `...` or `%`, a
# final newline, and a non-empty mapping. It must pass `helm lint --strict` and `helm template`,
# and every rendered container, initContainer, ephemeralContainer and image volume must name a
# well-formed repository with a version tag (with a digit, not starting with `latest`) and an
# `@sha256:` digest. The rendered manifests may not use YAML tags, such as !!str or !foo.
#
# Usage:
#   scripts/check-presets.sh [CHARTS]      CHARTS defaults to ./charts
#
# Output: `check-presets: <path>: <reason>` on stderr per failure, then how many presets passed.
# Exit:   0 all presets OK, or there are none; 1 a failure, or helm or ruby missing; 2 bad usage.

set -uo pipefail
export LC_ALL=C
shopt -s nullglob dotglob # hidden entries must be seen, not skipped

TOTAL=0
PASSED=0
FAILURES=0
ERRFILE=""

# Reads a preset on stdin and prints why it is not one plain YAML document. Helm 3 reads only
# the first document of a values file and Helm 4 splits the text itself and merges the parts.
DOCUMENT_CHECK=""
read -r -d '' DOCUMENT_CHECK <<'RUBY' || true
# encoding: utf-8 (without it -e is US-ASCII here, which has no \p{Cc})
# the character class of scripts/check-skills-yaml.rb: control, format (byte-order mark,
# zero-width, bidi), line and paragraph separator, private-use and default-ignorable
HIDDEN = /[\p{Cc}\p{Cf}\p{Zl}\p{Zp}\p{Co}\p{Default_Ignorable_Code_Point}]/

def problem(text)
  return "is not valid UTF-8" unless text.valid_encoding?
  text.gsub("\r\n", "\n").each_line.with_index(1) do |line, number|
    char = line.delete("\t\n")[HIDDEN]
    next unless char
    return format("has a control, invisible or line-break character (U+%04X), first on line %d", char.ord, number)
  end
  marker = /^(?:---|\.\.\.|%)/.match(text)
  return "has a line that starts with ---, ... or %, first on line #{marker.pre_match.count("\n") + 1}" if marker
  # in a trailing block string Helm 4 adds the missing newline to the value and Helm 3 does not
  return "has no final newline" unless text.empty? || text.end_with?("\n")
  document = YAML.parse_stream(text).children.first
  top = document && document.children.first
  "is not one non-empty YAML mapping" unless top.is_a?(Psych::Nodes::Mapping) && !top.children.empty?
rescue Psych::SyntaxError => e
  "is not valid YAML: #{e.message}"
end

reason = problem($stdin.read)
puts reason if reason
RUBY

# Reads the rendered manifests on stdin and prints one line per image problem.
IMAGE_CHECK=""
read -r -d '' IMAGE_CHECK <<'RUBY' || true
# optional registry host and port, then lowercase path components
HOST_LABEL = "[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?"
PATH_PART = "[a-z0-9]+(?:(?:[._]|__|-+)[a-z0-9]+)*"
REPOSITORY = %r{\A(?:#{HOST_LABEL}(?:\.#{HOST_LABEL})*(?::\d+)?/)?#{PATH_PART}(?:/#{PATH_PART})*\z}

def problem(image)
  return "contains whitespace" if image =~ /\s/
  name, digest = image.split("@", 2)
  # only the last path component can hold a tag: a colon before a slash is a registry port
  path = name.to_s.split("/", -1)
  repo, tag = path.pop.to_s.split(":", 2)
  return "has no repository name" if repo.to_s.empty?
  return "has a malformed repository name" unless [*path, repo].join("/") =~ REPOSITORY
  return "has no tag" if tag.to_s.empty?
  return "uses the latest tag" if tag.start_with?("latest")
  return "has a malformed tag" unless tag =~ /\A\w[\w.-]{0,127}\z/
  return "has a tag that is not a version (no digit)" unless tag =~ /\d/
  return "has no @sha256: digest" if digest.nil?
  return "has a malformed digest" unless digest =~ /\Asha256:[0-9a-f]{64}\z/
  nil
end

def check(kind, name, image)
  reason = image.is_a?(String) ? problem(image) : "is missing"
  puts "#{kind} '#{name}': image #{image.inspect} #{reason}" if reason
end

def check_entries(key, entries)
  case key
  when "containers", "initContainers", "ephemeralContainers"
    entries.each do |container|
      container = {} unless container.is_a?(Hash)
      @count += 1
      check(key.chomp("s"), container["name"], container["image"])
    end
  when "volumes"
    entries.each do |volume|
      # only an image volume names an image
      next unless volume.is_a?(Hash) && !volume["image"].nil?
      source = volume["image"]
      check("volume", volume["name"], source.is_a?(Hash) ? source["reference"] : nil)
    end
  end
end

def walk(node)
  case node
  when Array then node.each { |child| walk(child) }
  when Hash
    node.each do |key, value|
      check_entries(key, value) if value.is_a?(Array)
      walk(value)
    end
  end
end

# For parsing and conversion only, so that a bug in the checks above still shows as a crash.
# to_ruby raises more than Psych's own errors: Psych 3.1 gives ArgumentError for +.inf.
def read_yaml
  yield
rescue StandardError => e
  puts "rendered manifests cannot be read as YAML: #{e.message.tr("\r\n", " ")}"
  exit
end

# No tag may reach to_ruby, which is as unsafe as load_stream: a tag can make it build any
# object, or keep containers where walk() cannot see them. Without tags it builds plain values.
documents = read_yaml { YAML.parse_stream($stdin.read).children }
tagged = documents.flat_map(&:to_a).find(&:tag)
if tagged
  # nodes have a position from Psych 3.1; it counts lines from 0
  line = " on line #{tagged.start_line + 1}" if tagged.respond_to?(:start_line)
  # dump escapes control and non-ASCII characters: a tag can spell a newline as %0A
  puts "rendered manifests use the YAML tag #{tagged.tag.dump}#{line}; tags are not allowed"
else
  @count = 0
  read_yaml { documents.map(&:to_ruby) }.each { |value| walk(value) }
  puts "rendered no container images" if @count.zero?
end
RUBY

# report PATH REASON [DETAIL]
report() {
  local path="$1" reason="$2" detail="${3:-}"
  echo "check-presets: ${path}: ${reason}" >&2
  if [[ -n "$detail" ]]; then
    printf '%s\n' "$detail" | sed 's/^/    /' >&2
  fi
  FAILURES=$((FAILURES + 1))
}

# run_ruby PRESET NAME SCRIPT: runs SCRIPT on stdin; each line it prints is a failure
run_ruby() {
  local preset="$1" name="$2" script="$3" problems status line
  problems="$(ruby -Eutf-8:utf-8 -ryaml -e "$script" 2>"$ERRFILE")" && status=0 || status=$?
  if [[ $status -ne 0 ]]; then
    report "$preset" "the ${name} exited with status ${status}" "$(cat "$ERRFILE")"
  elif [[ -n "$problems" ]]; then
    while IFS= read -r line; do
      report "$preset" "$line"
    done <<<"$problems"
  fi
}

check_preset() {
  local chart="$1" preset="$2" output manifest
  local before=$FAILURES
  TOTAL=$((TOTAL + 1))
  # shellcheck disable=SC2094 # run_ruby only names the preset in messages, it never writes it
  run_ruby "$preset" "document check" "$DOCUMENT_CHECK" <"$preset"
  if ! output="$(helm lint --strict "$chart" -f "$preset" 2>&1)"; then
    report "$preset" "helm lint --strict failed" "$output"
  fi
  # lint does not fail on `required` or `fail`, so the render is a separate check
  if manifest="$(helm template "$chart" -f "$preset" 2>"$ERRFILE")"; then
    run_ruby "$preset" "image check" "$IMAGE_CHECK" <<<"$manifest"
  else
    report "$preset" "helm template failed" "$(cat "$ERRFILE")"
  fi
  if [[ $FAILURES -eq $before ]]; then
    PASSED=$((PASSED + 1))
  fi
}

# Anything in presets/ that is not a preset would be skipped, so it is a failure. No comma can
# be in a name: helm splits -f on it.
check_chart() {
  local chart="$1" presets="$1/presets" entry name
  if [[ -L "$presets" ]]; then
    report "$presets" "symlink not allowed: presets/ must be a real directory"
    return 0
  fi
  [[ -e "$presets" ]] || return 0
  if [[ ! -d "$presets" ]]; then
    report "$presets" "not a directory"
    return 0
  fi
  for entry in "$presets"/*; do
    name="${entry##*/}"
    [[ "$name" == ".DS_Store" ]] && continue # macOS Finder metadata, ignored by git
    if [[ -L "$entry" ]]; then
      report "$entry" "symlink not allowed: a preset must be a real file"
    elif [[ -f "$entry" && "$name" =~ ^[a-z0-9][a-z0-9-]*\.yaml$ ]]; then
      check_preset "$chart" "$entry"
    else
      report "$entry" "not a preset: presets/ may hold only <server>.yaml files, <server> in a-z, 0-9 and -"
    fi
  done
}

require_tools() {
  if ! command -v helm >/dev/null 2>&1; then
    echo "check-presets: helm not found: install it with 'brew install helm', or see https://helm.sh/docs/intro/install/" >&2
    exit 1
  fi
  if ! command -v ruby >/dev/null 2>&1; then
    echo "check-presets: ruby not found: presets and rendered images are read with Ruby's YAML parser; ruby ships with macOS, and 'apt install ruby' installs it on Debian and Ubuntu" >&2
    exit 1
  fi
}

main() {
  if [[ $# -gt 1 ]]; then
    echo "usage: check-presets.sh [CHARTS]" >&2
    exit 2
  fi
  local charts="${1:-charts}" chart
  charts="${charts%/}"
  if [[ ! -d "$charts" ]]; then
    echo "check-presets: ${charts}: not a directory" >&2
    exit 2
  fi
  require_tools
  ERRFILE="$(mktemp "${TMPDIR:-/tmp}/mcp-check-presets.XXXXXX")" || exit 1
  trap 'rm -f "$ERRFILE"' EXIT

  for chart in "$charts"/*; do
    [[ -d "$chart" ]] && check_chart "$chart"
  done

  if [[ $TOTAL -eq 0 && $FAILURES -eq 0 ]]; then
    echo "check-presets: no presets under ${charts}; nothing to check"
    exit 0
  fi
  echo "check-presets: ${PASSED} of ${TOTAL} presets passed"
  [[ $FAILURES -eq 0 ]] || exit 1
}

main "$@"
