#!/usr/bin/env bash
# Print, as Markdown, what a release would publish: the charts in $CHARTS (<name>=<version> words, from
# list-unpublished-charts.sh), each with a diff link and its release notes, from
# docs/releases/<name>-<version>.md. Run from the repository root.
# Usage: scripts/summarize-unpublished-charts.sh <index.yaml>
# Also reads GITHUB_SERVER_URL, GITHUB_REPOSITORY and GITHUB_SHA.
set -euo pipefail

if ! command -v ruby >/dev/null 2>&1; then
  echo "summarize-unpublished-charts: ruby not found: it ships with macOS; on Debian and Ubuntu run 'apt install ruby'" >&2
  exit 1
fi

exec ruby -Eutf-8:utf-8 -ryaml -rdate - "$@" <<'RUBY'
# encoding: utf-8
abort 'usage: summarize-unpublished-charts.sh <index.yaml>' unless ARGV.size == 1

def load_yaml(path)
  YAML.safe_load(File.read(path), permitted_classes: [Date, Time], aliases: true)
end

listed = ENV.fetch('CHARTS').split
entries = load_yaml(ARGV.first).fetch('entries')
repo = "#{ENV.fetch('GITHUB_SERVER_URL')}/#{ENV.fetch('GITHUB_REPOSITORY')}"
puts listed.empty? ? 'Nothing to publish: the index lists every chart version.' : '## To be published'

Dir.glob('charts/*/Chart.yaml').sort.each do |path|
  chart = load_yaml(path)
  name, version = chart.values_at('name', 'version')
  next unless listed.include?("#{name}=#{version}")

  file = "docs/releases/#{name}-#{version}.md"
  notes = File.file?(file) ? File.read(file) : ''
  # the rules of check-release-notes.sh; the limit also keeps the step's summary well under 1 MiB
  abort "#{file}: missing, empty or over 125000 bytes" if notes.b.strip.empty? || notes.bytesize > 125_000

  puts '', "### #{name} #{version}", ''
  last = entries.fetch(name, []).dig(0, 'version') # Helm sorts the highest version first
  # gh-pages is not protected, so its text is checked before it goes into Markdown
  abort "index.yaml: unsafe version #{last.inspect}" if last && !(last.is_a?(String) && last =~ /\A[A-Za-z0-9.+_-]+\z/)
  if last
    diff = "#{repo}/compare/#{name}-#{last}...#{ENV.fetch('GITHUB_SHA')}"
    puts "Last published: #{last} ([diff since that release](#{diff}))"
  else
    puts 'Last published: none, this is the first release'
  end
  # as Markdown, unescaped: the file is reviewed in this repository
  puts '', notes
end
RUBY
