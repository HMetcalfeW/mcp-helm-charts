#!/usr/bin/env bash
# Check the agent skills, and the instruction files agents read.
# Usage: scripts/check-skills.sh [ROOT]   (ROOT defaults to the repository root)
set -euo pipefail

if ! command -v ruby >/dev/null 2>&1; then
  echo "check-skills: ruby not found: it ships with macOS; on Debian and Ubuntu run 'apt install ruby'" >&2
  exit 1
fi

exec ruby -Eutf-8:utf-8 -ryaml - "${1:-$(dirname "${BASH_SOURCE[0]}")/..}" <<'RUBY'
# encoding: utf-8
# control, format (bidi, zero-width, tag), line separator, private-use and invisible characters
HIDDEN = /[\p{Cc}\p{Cf}\p{Zl}\p{Zp}\p{Co}\p{Default_Ignorable_Code_Point}]/
# others, such as hooks or allowed-tools, can run commands or widen permissions
FIELDS = %w[name description license compatibility metadata].freeze

Dir.chdir(ARGV.fetch(0))
@failures = 0

def report(path, reason)
  warn "#{path}: #{reason}"
  @failures += 1
end

def entries(dir)
  File.directory?(dir) ? Dir.children(dir).sort : []
end

def check_frontmatter(path, name)
  front = File.read(path).scrub[/\A---\n(.*?)^---$/m, 1]
  return report(path, 'frontmatter is missing or not closed') unless front

  data = YAML.safe_load(front)
  return report(path, 'frontmatter is not a map') unless data.is_a?(Hash)

  (data.keys - FIELDS).each { |key| report(path, "unsupported frontmatter field #{key.inspect}") }
  report(path, "name must be #{name.inspect}") unless data['name'] == name
  text = data['description']
  return if text.is_a?(String) && !text.strip.empty? && text.length <= 1024

  report(path, 'description must be a non-empty string of at most 1024 characters')
rescue Psych::Exception => e
  report(path, "frontmatter is not valid YAML: #{e.message}")
end

skills = entries('.agents/skills').select { |name| File.directory?(".agents/skills/#{name}") }
report('.agents/skills', 'no skills found') if skills.empty?
skills.each do |name|
  dir = ".agents/skills/#{name}"
  # the listing keeps the exact case, also on a case-insensitive disk
  if entries(dir).include?('SKILL.md') && File.file?("#{dir}/SKILL.md")
    check_frontmatter("#{dir}/SKILL.md", name)
  else
    report(dir, 'SKILL.md is missing')
  end
  link = ".claude/skills/#{name}"
  # the text alone is not enough: a symlinked parent can lead the same text elsewhere
  real = File.realpath(link) if File.symlink?(link) && File.exist?(link)
  next if real == "#{File.realpath('.')}/#{dir}" && File.readlink(link) == "../../#{dir}"

  report(link, "must be a symlink to ../../#{dir} that resolves inside this repository")
end
(entries('.claude/skills') - skills).each do |name|
  report(".claude/skills/#{name}", "has no skill in .agents/skills/#{name}")
end

# tracked files, and new ones not yet added
list = IO.popen(%w[git ls-files -z --cached --others --exclude-standard -- .agents AGENTS.md CLAUDE.md], &:read)
abort 'check-skills: git ls-files failed' unless $?.success?
list.split("\0").uniq.each do |path|
  next unless File.exist?(path) || File.symlink?(path) # deleted, not yet staged
  next report(path, 'not a regular file, so its content is not checked') unless File.lstat(path).file?

  File.binread(path).each_line.with_index(1) do |line, number|
    line.force_encoding('UTF-8')
    if !line.valid_encoding?
      report(path, "line #{number}: invalid UTF-8")
    elsif (char = line.delete("\t\n")[HIDDEN])
      report(path, format('line %d: hidden character U+%04X', number, char.ord))
    end
  end
end

exit 1 if @failures > 0
puts "check-skills: #{skills.size} skills OK"
RUBY
