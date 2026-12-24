#!/usr/bin/env bash
# Check that each chart (CHARTS/*/Chart.yaml) has release notes, NOTES/<name>-<version>.md, for its
# version. Prints <name>-<version>, the release's tag, for each chart; on failure prints none.
# Usage: scripts/check-release-notes.sh [CHARTS] [NOTES]   (defaults: ./charts ./docs/releases)
set -euo pipefail

if ! command -v ruby >/dev/null 2>&1; then
  echo "check-release-notes: ruby not found: it ships with macOS; on Debian and Ubuntu run 'apt install ruby'" >&2
  exit 1
fi

exec ruby -Eutf-8:utf-8 -ryaml -rdate - "$@" <<'RUBY'
# encoding: utf-8
# names and versions end up in file names and release tags
SAFE = /\A[A-Za-z0-9.+_-]+\z/
# GitHub refuses a longer release body
LIMIT = 125_000

abort 'usage: check-release-notes.sh [CHARTS] [NOTES]' if ARGV.size > 2
charts, notes = ARGV
charts ||= 'charts'
notes ||= 'docs/releases'

paths = Dir.glob("#{charts}/*/Chart.yaml").sort
abort "#{charts}: no charts (*/Chart.yaml)" if paths.empty?

failures = []
releases = paths.map do |path|
  begin
    chart = YAML.safe_load(File.read(path), permitted_classes: [Date, Time], aliases: true)
  rescue SystemCallError, ArgumentError, Psych::Exception => e
    next failures << "#{path}: cannot be read as YAML: #{e.message}"
  end
  name, version = chart.values_at('name', 'version') if chart.is_a?(Hash)
  unless [name, version].all? { |value| value.is_a?(String) && value =~ SAFE }
    next failures << "#{path}: name and version must be strings of A-Z a-z 0-9 . + _ -"
  end

  release = "#{name}-#{version}"
  file = "#{notes}/#{release}.md"
  if !File.file?(file)
    failures << "#{file}: missing: write the release notes of #{name} #{version}"
  elsif File.binread(file).strip.empty?
    failures << "#{file}: empty: write the release notes of #{name} #{version}"
  elsif File.size(file) > LIMIT
    failures << "#{file}: #{File.size(file)} bytes, over the #{LIMIT} a release body holds"
  end
  release
end

abort failures.join("\n") unless failures.empty?
puts releases
RUBY
