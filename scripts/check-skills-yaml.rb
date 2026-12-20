#!/usr/bin/env ruby
# frozen_string_literal: true

# check-skills-yaml.rb - Validate the SKILL.md files of the repo's agent skills.
#
# This is the only validator of a skill's content. scripts/check-skills.sh checks the
# directory structure and the symlinks, then calls this script once for all skills. Psych
# (Ruby's standard-library YAML parser) decides what the frontmatter means, so what is
# accepted here is read the same way by any YAML-based tool.
#
# Usage:
#   ruby scripts/check-skills-yaml.rb ROOT NAME...
#
# For each NAME it reads ROOT/.agents/skills/NAME/SKILL.md and checks it against the Agent
# Skills format: LF line endings, no control, invisible or line-separator characters, fewer
# than 500 lines, a frontmatter that is a map of strings with only the allowed fields, and a
# `name` that equals NAME.
# Output: one `check-skills: <path>: <message>` line on stderr per violation.
# Exit:   0 all valid; 1 one or more violations; 2 bad usage.
#
# Compatible with Ruby 2.6 (Psych 3.1) and later.

require 'yaml'

ALLOWED_FIELDS = %w[name description license compatibility metadata allowed-tools].freeze
NAME_PATTERN = /\A[a-z0-9]+(-[a-z0-9]+)*\z/.freeze
# Control (Cc, includes tab, CR and the C1 controls), format (Cf: bidi overrides, zero-width),
# line and paragraph separators (Zl, Zp) and private-use (Co) characters.
UNSAFE_CHARACTER = /[\p{Cc}\p{Cf}\p{Zl}\p{Zp}\p{Co}]/.freeze
INVISIBLE_ONLY = /\A[\p{Z}\p{Cc}\p{Cf}\p{Co}\s]*\z/.freeze
MAX_SKILL_LINES = 500 # SKILL.md must have fewer lines than this
LIMITS = { 'name' => 64, 'description' => 1024, 'compatibility' => 500 }.freeze

def describe(value)
  case value
  when true, false then 'a boolean'
  when nil then 'null'
  when String then 'a string'
  when Integer then 'an integer'
  when Float then 'a float'
  when Array then 'a list'
  when Hash then 'a map'
  else value.class.to_s
  end
end

def codepoint(char)
  format('U+%04X', char.ord)
end

# The lines between the two --- lines (line endings untouched), or nil if a delimiter is missing.
def frontmatter_lines(text)
  lines = text.split("\n", -1)
  return nil unless lines.first && lines.first.chomp("\r") == '---'

  closing = (1...lines.length).find { |index| lines[index].chomp("\r") == '---' }
  closing && lines[1...closing]
end

# Raw-text rules. They run before parsing because they protect comments, which no parser reads.
def check_raw_characters(lines)
  violations = []
  lines.each_with_index do |line, index|
    number = index + 2 # line 1 of the file is the opening ---
    if line.include?("\r")
      violations << "frontmatter line #{number} contains a carriage return (CR); use LF line endings"
    elsif (char = line[UNSAFE_CHARACTER])
      violations << "frontmatter line #{number} contains a line separator, control or invisible character (#{codepoint(char)})"
    end
  end
  violations
end

def top_level_line_count(lines)
  lines.count do |line|
    stripped = line.strip
    !stripped.empty? && !stripped.start_with?('#') && !line.start_with?(' ')
  end
end

# Anchors, tags, aliases, non-scalar keys and duplicate keys at any level, from the AST
# (safe_load silently keeps the last of two equal keys).
def check_nodes(violations, node, path)
  violations << 'YAML anchors are not allowed in frontmatter' if node.respond_to?(:anchor) && node.anchor
  violations << 'YAML tags are not allowed in frontmatter' if node.respond_to?(:tag) && node.tag
  case node
  when Psych::Nodes::Alias
    violations << 'YAML aliases are not allowed in frontmatter'
  when Psych::Nodes::Mapping
    check_mapping(violations, node, path)
  when Psych::Nodes::Sequence
    node.children.each { |child| check_nodes(violations, child, path) }
  end
end

def check_mapping(violations, node, path)
  seen = {}
  node.children.each_slice(2) do |key_node, value_node|
    key = key_node.is_a?(Psych::Nodes::Scalar) ? key_node.value : nil
    if key.nil?
      violations << 'frontmatter has a key that is not a plain scalar'
    elsif seen[key]
      violations << "duplicate key '#{key}' #{path.empty? ? 'at the top level' : "in #{path}"}"
    end
    seen[key] = true if key
    check_nodes(violations, key_node, path)
    check_nodes(violations, value_node, key || path) if value_node
  end
end

# Returns the map of the frontmatter, or nil after recording why it could not be read.
def parse_frontmatter(violations, front)
  top = Psych.parse(front)
  top = top.root if top.respond_to?(:root)
  unless top.is_a?(Psych::Nodes::Mapping)
    kind = top.is_a?(Psych::Nodes::Sequence) ? 'a list' : (top ? 'a scalar' : 'null')
    violations << "frontmatter is read by YAML as #{kind}, not a map"
    return nil
  end
  check_nodes(violations, top, '')
  return nil unless violations.empty?

  Psych.safe_load(front, permitted_classes: [], permitted_symbols: [], aliases: false)
rescue Psych::DisallowedClass => e
  violations << "YAML reads a value as #{e.message.sub(/\ATried to load unspecified class: /, '')}, not a string; wrap it in double quotes"
  nil
rescue Psych::Exception => e
  violations << "frontmatter is not valid YAML: #{e.message.lines.first.to_s.strip}"
  nil
end

# A decoded string value: a String, within its length limit, with no unsafe characters.
def check_string(violations, label, value)
  unless value.is_a?(String)
    violations << "#{label} is read by YAML as #{describe(value)}, not a string; wrap it in double quotes"
    return false
  end
  if (limit = LIMITS[label]) && value.length > limit
    violations << "#{label} is #{value.length} characters, the limit is #{limit}"
  end
  if (char = value[UNSAFE_CHARACTER])
    violations << "#{label} contains a line separator, control or invisible character (#{codepoint(char)})"
  end
  true
end

def check_metadata(violations, value)
  unless value.is_a?(Hash)
    violations << "metadata is read by YAML as #{describe(value)}, not a map of strings"
    return
  end
  value.each do |key, entry|
    unless key.is_a?(String)
      violations << "metadata key #{key.inspect} is read by YAML as #{describe(key)}, not a string; wrap it in double quotes"
      next
    end
    check_string(violations, "metadata key '#{key}'", entry)
  end
end

def blank?(value)
  value.empty? || INVISIBLE_ONLY.match?(value)
end

def check_name(violations, value, dir_name)
  return unless check_string(violations, 'name', value)

  if blank?(value)
    violations << 'name is blank'
  elsif !NAME_PATTERN.match?(value)
    violations << "name '#{value}' is invalid: use lowercase letters, digits and single hyphens"
  elsif value != dir_name
    violations << "name '#{value}' must equal the directory name '#{dir_name}'"
  end
end

def check_fields(violations, data, dir_name)
  data.each do |key, value|
    if !key.is_a?(String)
      violations << "field #{key.inspect} is read by YAML as #{describe(key)}, not a string; wrap it in double quotes"
    elsif !ALLOWED_FIELDS.include?(key)
      violations << "unsupported field '#{key}': use only #{ALLOWED_FIELDS.join(', ')}"
    elsif key == 'name'
      check_name(violations, value, dir_name)
    elsif key == 'metadata'
      check_metadata(violations, value)
    elsif check_string(violations, key, value) && key == 'description' && blank?(value)
      violations << 'description is blank'
    end
  end
  violations << 'name is missing' unless data.key?('name')
  violations << 'description is missing' unless data.key?('description')
end

def validate(file, dir_name)
  text = File.binread(file).force_encoding('UTF-8')
  return ['file is not valid UTF-8'] unless text.valid_encoding?
  return ['file contains a NUL byte'] if text.include?("\x00")

  violations = []
  line_count = text.count("\n") + (text.empty? || text.end_with?("\n") ? 0 : 1)
  if line_count >= MAX_SKILL_LINES
    violations << "too long: #{line_count} lines, the limit is fewer than #{MAX_SKILL_LINES}; move detail to references/"
  end
  lines = frontmatter_lines(text)
  return violations << 'frontmatter missing or not closed' unless lines

  raw = check_raw_characters(lines)
  return violations + raw unless raw.empty?

  front = lines.join("\n") + "\n"
  parse_errors = []
  data = parse_frontmatter(parse_errors, front)
  return violations + parse_errors unless data.is_a?(Hash)

  expected = top_level_line_count(lines)
  if data.length != expected
    violations << "frontmatter has #{expected} top-level #{expected == 1 ? 'line' : 'lines'} but YAML reads #{data.length} #{data.length == 1 ? 'key' : 'keys'}"
  end
  check_fields(violations, data, dir_name)
  violations
end

if ARGV.length < 2
  warn 'usage: check-skills-yaml.rb ROOT NAME...'
  exit 2
end

root = ARGV.shift
failed = false
ARGV.each do |name|
  path = ".agents/skills/#{name}/SKILL.md"
  begin
    violations = validate(File.join(root, path), name)
  rescue SystemCallError => e
    violations = ["cannot read: #{e.message}"]
  end
  violations.each { |message| warn "check-skills: #{path}: #{message}" }
  failed ||= !violations.empty?
end
exit(failed ? 1 : 0)
