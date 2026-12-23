#!/usr/bin/env bash
# Print <name>=<version> for each chart (CHARTS/*/Chart.yaml) whose version the Helm index lacks.
# Fails when such a version is lower, prerelease parts aside, than one the index has for that chart.
# Usage: scripts/list-unpublished-charts.sh <index.yaml> [CHARTS]   (CHARTS defaults to ./charts)
set -euo pipefail

if ! command -v ruby >/dev/null 2>&1; then
  echo "list-unpublished-charts: ruby not found: it ships with macOS; on Debian and Ubuntu run 'apt install ruby'" >&2
  exit 1
fi

exec ruby -Eutf-8:utf-8 -ryaml -rdate - "$@" <<'RUBY'
# encoding: utf-8
# names and versions end up in workflow outputs and job summaries
SAFE = /\A[A-Za-z0-9.+_-]+\z/

abort 'usage: list-unpublished-charts.sh <index.yaml> [CHARTS]' unless [1, 2].include?(ARGV.size)
index_path, charts = ARGV
charts ||= 'charts'

def load_yaml(path)
  YAML.safe_load(File.read(path), permitted_classes: [Date, Time], aliases: true)
rescue SystemCallError, ArgumentError, Psych::Exception => e
  abort "#{path}: cannot be read as YAML: #{e.message}"
end

# major.minor.patch as numbers; prerelease and build parts are ignored
def core(version)
  version.to_s[/\A[^-+]*/].split('.').map(&:to_i)
end

index = load_yaml(index_path)
entries = index['entries'] if index.is_a?(Hash)
# anything else is a broken read, not an index with nothing published
abort "#{index_path}: not a Helm index: no entries mapping" unless entries.is_a?(Hash)

paths = Dir.glob("#{charts}/*/Chart.yaml").sort
abort "#{charts}: no charts (*/Chart.yaml)" if paths.empty?

unpublished = paths.map do |path|
  chart = load_yaml(path)
  abort "#{path}: not a mapping" unless chart.is_a?(Hash)

  name, version = %w[name version].map do |key|
    value = chart[key]
    next value if value.is_a?(String) && value =~ SAFE

    abort "#{path}: #{key} #{value.inspect} must be a string of A-Z a-z 0-9 . + _ -"
  end
  releases = entries.fetch(name, [])
  unless releases.is_a?(Array) && releases.all? { |release| release.is_a?(Hash) }
    abort "#{index_path}: entries.#{name} is not a list of releases"
  end

  next if releases.any? { |release| release['version'] == version }

  highest = releases.map { |release| release['version'] }.max_by { |other| core(other) }
  if (core(highest) <=> core(version)).positive?
    # inspect: the index's text must not start a line of its own in the job log
    abort "#{path}: #{name} #{version} is lower than #{highest.inspect}, which #{index_path} already has"
  end
  "#{name}=#{version}"
end
# printed last, so a failure never leaves a partial list on stdout
unpublished.compact.each { |line| puts line }
RUBY
