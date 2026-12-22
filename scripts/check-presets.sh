#!/usr/bin/env bash
# Lint and render every preset (CHARTS/<chart>/presets/<name>.yaml) and check its image pins.
# Usage: scripts/check-presets.sh [CHARTS]   (CHARTS defaults to ./charts)
set -euo pipefail

if ! command -v ruby >/dev/null 2>&1; then
  echo "check-presets: ruby not found: it ships with macOS; on Debian and Ubuntu run 'apt install ruby'" >&2
  exit 1
fi

exec ruby -Eutf-8:utf-8 -ryaml -ropen3 - "${1:-charts}" <<'RUBY'
# encoding: utf-8
# a tag with a digit that does not start with "latest", then a sha256 digest
PINNED = /\A[^\s@]+:(?!latest)(?=[\w.-]*\d)\w[\w.-]*@sha256:[0-9a-f]{64}\z/

charts = ARGV.fetch(0)
abort "#{charts}: not a directory" unless File.directory?(charts)
unless system('helm', 'version', out: File::NULL, err: File::NULL)
  abort "check-presets: helm not found or broken: run 'brew install helm', or see https://helm.sh/docs/intro/install/"
end
@failures = 0

def report(path, reason)
  warn "#{path}: #{reason}"
  @failures += 1
end

# Returns what helm printed on stdout, or nil after reporting the failure.
def helm(preset, *args)
  out, err, status = Open3.capture3('helm', *args, '-f', preset)
  return out if status.success?

  report(preset, "helm #{args.first} failed\n#{out}#{err}")
  nil
end

# Every value under a repeated key, not only the first: Kubernetes uses the last.
def lookup(mapping, wanted)
  mapping.children.each_slice(2).select { |key, _| key.respond_to?(:value) && key.value == wanted }.map(&:last)
end

# Walks the parse tree of every rendered document, so no YAML tag can build an object.
def check_images(preset, manifest)
  found = 0
  YAML.parse_stream(manifest).each do |node|
    next unless node.is_a?(Psych::Nodes::Mapping)

    lookup(node, 'image').each do |value|
      # an image volume names its image in `reference`; a mapping without one fails below
      refs = value.is_a?(Psych::Nodes::Mapping) ? lookup(value, 'reference') : []
      (refs.empty? ? [value] : refs).each do |ref|
        image = ref.value if ref.respond_to?(:value)
        found += 1
        next if image.to_s =~ PINNED

        report(preset, "image #{image.inspect} needs a version tag and an @sha256: digest")
      end
    end
  end
  report(preset, 'rendered no image') if found.zero?
end

def check_preset(chart, preset)
  helm(preset, 'lint', '--strict', chart)
  manifest = helm(preset, 'template', 'test', chart)
  check_images(preset, manifest) if manifest
  text = File.read(preset) # one document only: Helm 4 merges later ones, which could change the mode
  values = YAML.safe_load(text, aliases: true) if YAML.parse_stream(text).children.size == 1
  report(preset, 'must set mode: native, in one YAML document') unless values.is_a?(Hash) && values['mode'] == 'native'
rescue Psych::Exception => e
  report(preset, "cannot be read as YAML: #{e.message}")
end

total = 0
Dir.children(charts).sort.each do |chart|
  chart = File.join(charts, chart)
  dir = File.join(chart, 'presets')
  next unless File.exist?(dir) || File.symlink?(dir)
  next report(dir, 'not a directory') unless File.directory?(dir)

  Dir.children(dir).sort.each do |name|
    preset = File.join(dir, name)
    unless name =~ /\A[a-z0-9-]+\.yaml\z/ && File.lstat(preset).file?
      next report(preset, 'not a preset: only regular files named <a-z, 0-9, ->.yaml belong here')
    end

    total += 1
    check_preset(chart, preset)
  end
end

exit 1 if @failures > 0
puts "check-presets: #{total} presets OK"
RUBY
