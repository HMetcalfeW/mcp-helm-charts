#!/usr/bin/env ruby
# frozen_string_literal: true

# check-skills-yaml.rb - Parse a SKILL.md frontmatter with a real YAML parser.
#
# scripts/check-skills.sh enforces a restricted frontmatter with plain bash rules and
# messages a person can act on. This helper is the backstop: it asks Psych (Ruby's YAML
# parser, standard library only) how the frontmatter really parses, so a value that YAML
# reads as a number, boolean, date or null cannot slip past the bash rules.
#
# Usage:
#   ruby scripts/check-skills-yaml.rb SKILL.md [DISPLAY_PATH]
#
# DISPLAY_PATH is the path printed in messages (default: SKILL.md as given).
# Output: one `check-skills: <path>: <message>` line on stderr per violation.
# Exit:   0 the frontmatter parses to strings only; 1 one or more violations; 2 bad usage.
#
# Compatible with Ruby 2.6 (Psych 3.1) and later.

require 'yaml'

DISPLAY = ARGV[1] || ARGV[0]

def fail_with(violations, message)
  violations << message
end

def report(violations)
  violations.each { |message| warn "check-skills: #{DISPLAY}: #{message}" }
  exit(violations.empty? ? 0 : 1)
end

def usage
  warn 'usage: check-skills-yaml.rb SKILL.md [DISPLAY_PATH]'
  exit 2
end

# The text between the first line `---` and the next line `---`, or nil.
def frontmatter_of(text)
  lines = text.split("\n", -1).map { |line| line.chomp("\r") }
  return nil unless lines.first == '---'

  closing = lines[1..-1].index('---')
  return nil if closing.nil?

  lines[1, closing].join("\n") + "\n"
end

def describe(value)
  case value
  when true, false then 'a boolean'
  when nil then 'null'
  when Integer then 'an integer'
  when Float then 'a float'
  when Array then 'a list'
  when Hash then 'a map'
  else value.class.to_s
  end
end

def check_string_value(violations, label, value)
  unless value.is_a?(String)
    fail_with(violations, "#{label} is read by YAML as #{describe(value)}, not a string; wrap it in double quotes")
    return
  end
  return unless %w[name description].include?(label) && value.strip.empty?

  fail_with(violations, "#{label} is blank")
end

def check_metadata(violations, value)
  unless value.is_a?(Hash)
    fail_with(violations, "metadata is read by YAML as #{describe(value)}, not a map of strings")
    return
  end
  value.each do |key, entry|
    unless key.is_a?(String)
      fail_with(violations, "metadata key #{key.inspect} is read by YAML as #{describe(key)}, not a string; wrap it in double quotes")
      next
    end
    next if entry.is_a?(String)

    fail_with(violations, "metadata key '#{key}' is read by YAML as #{describe(entry)}, not a string; wrap it in double quotes")
  end
end

def check_document(violations, data)
  unless data.is_a?(Hash)
    fail_with(violations, "frontmatter is read by YAML as #{describe(data)}, not a map")
    return
  end
  data.each do |key, value|
    unless key.is_a?(String)
      fail_with(violations, "field #{key.inspect} is read by YAML as #{describe(key)}, not a string; wrap it in double quotes")
      next
    end
    if key == 'metadata'
      check_metadata(violations, value)
    else
      check_string_value(violations, key, value)
    end
  end
end

def parse(violations, text)
  Psych.safe_load(text, permitted_classes: [], permitted_symbols: [], aliases: false)
rescue Psych::DisallowedClass => e
  fail_with(violations, "YAML reads a value as #{e.message.sub(/\ATried to load unspecified class: /, '')}, not a string; wrap it in double quotes")
  nil
rescue Psych::BadAlias
  fail_with(violations, 'YAML aliases and anchors are not allowed in frontmatter')
  nil
rescue Psych::SyntaxError => e
  fail_with(violations, "frontmatter is not valid YAML: #{e.message.lines.first.to_s.strip}")
  nil
end

usage unless ARGV.length == 1 || ARGV.length == 2

begin
  bytes = File.binread(ARGV[0])
rescue SystemCallError => e
  warn "check-skills: #{ARGV[0]}: cannot read: #{e.message}"
  exit 2
end

violations = []
if bytes.include?("\x00")
  fail_with(violations, 'file contains a NUL byte')
  report(violations)
end

text = bytes.dup.force_encoding('UTF-8')
unless text.valid_encoding?
  fail_with(violations, 'file is not valid UTF-8')
  report(violations)
end

front = frontmatter_of(text)
if front.nil?
  fail_with(violations, 'frontmatter missing or not closed')
  report(violations)
end

data = parse(violations, front)
check_document(violations, data) if violations.empty?
report(violations)
