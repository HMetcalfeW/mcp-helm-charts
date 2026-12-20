#!/usr/bin/env ruby
# frozen_string_literal: true

# check-skills-yaml.rb - Validate a SKILL.md frontmatter with a real YAML parser.
#
# When ruby is available this is the authoritative validator of a skill's frontmatter
# content: scripts/check-skills.sh keeps the directory structure, symlinks and line limit,
# and its bash rules for the frontmatter are only a best-effort fallback (and the source of
# the friendlier messages). Psych is Ruby's standard-library YAML parser, so what it
# reads is what a YAML-based tool reads.
#
# Usage:
#   ruby scripts/check-skills-yaml.rb SKILL.md [DISPLAY_PATH [DIR_NAME]]
#
# DISPLAY_PATH is the path printed in messages (default: SKILL.md as given). DIR_NAME is
# the skill's directory name; when given, `name` must equal it.
# Output: one `check-skills: <path>: <message>` line on stderr per violation.
# Exit:   0 the frontmatter is valid; 1 one or more violations; 2 bad usage.
#
# Compatible with Ruby 2.6 (Psych 3.1) and later.

require 'yaml'

ALLOWED_FIELDS = %w[name description license compatibility metadata allowed-tools].freeze
NAME_PATTERN = /\A[a-z0-9]+(-[a-z0-9]+)*\z/.freeze
MAX_NAME_LENGTH = 64
MAX_DESCRIPTION_LENGTH = 1024
MAX_COMPATIBILITY_LENGTH = 500
LINE_SEPARATORS = { 0x85 => 'U+0085', 0x2028 => 'U+2028', 0x2029 => 'U+2029' }.freeze

DISPLAY = ARGV[1] || ARGV[0]

def report(violations)
  violations.each { |message| warn "check-skills: #{DISPLAY}: #{message}" }
  exit(violations.empty? ? 0 : 1)
end

def usage
  warn 'usage: check-skills-yaml.rb SKILL.md [DISPLAY_PATH [DIR_NAME]]'
  exit 2
end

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

# Returns the frontmatter lines (between the two --- lines, line endings untouched), or
# nil when the delimiters are missing.
def frontmatter_lines(text)
  lines = text.split("\n", -1)
  return nil unless lines.first && lines.first.chomp("\r") == '---'

  closing = nil
  (1...lines.length).each do |index|
    if lines[index].chomp("\r") == '---'
      closing = index
      break
    end
  end
  return nil if closing.nil?

  lines[1...closing]
end

# True when the character at index +position+ sits inside a double-quoted string.
def inside_quotes?(line, position)
  quotes = 0
  escaped = false
  line[0...position].each_char do |char|
    if escaped
      escaped = false
    elsif char == '\\'
      escaped = true
    elsif char == '"'
      quotes += 1
    end
  end
  quotes.odd?
end

# Raw-text rules, before any YAML parsing: no CR, no line separators other than LF, no
# control characters (a tab only inside double quotes), comments included.
def check_characters(violations, lines)
  lines.each_with_index do |line, index|
    number = index + 2 # line 1 of the file is the opening ---
    line.each_char.with_index do |char, position|
      code = char.ord
      if char == "\r"
        violations << "frontmatter line #{number} contains a carriage return (CR); use LF line endings"
      elsif LINE_SEPARATORS.key?(code)
        violations << "frontmatter line #{number} contains the Unicode line separator #{LINE_SEPARATORS[code]}"
      elsif char == "\t"
        next if inside_quotes?(line, position)

        violations << "frontmatter line #{number} contains a tab outside double quotes"
      elsif code < 0x20 || (code >= 0x7F && code <= 0x9F)
        violations << format('frontmatter line %<n>d contains a control character (U+%<c>04X)', n: number, c: code)
      else
        next
      end
      break
    end
  end
end

# The number of lines that start a top-level entry: not blank, not a comment, not indented.
def top_level_lines(lines)
  lines.count do |line|
    stripped = line.strip
    !stripped.empty? && !stripped.start_with?('#') && !line.start_with?(' ', "\t")
  end
end

def scalar_key(node)
  node.is_a?(Psych::Nodes::Scalar) ? node.value : nil
end

# Walks the AST: anchors, tags, aliases and duplicate keys at any level.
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
    key = scalar_key(key_node)
    if key.nil?
      violations << 'frontmatter has a key that is not a plain scalar'
    elsif seen[key]
      where = path.empty? ? 'at the top level' : "in #{path}"
      violations << "duplicate key '#{key}' #{where}"
    else
      seen[key] = true
    end
    check_nodes(violations, key_node, path)
    check_nodes(violations, value_node, key.nil? ? path : key) if value_node
  end
end

# Returns true when the AST is a map with no anchors, tags, aliases or duplicate keys.
def parse_ast(violations, front)
  document = Psych.parse(front)
  unless document
    violations << 'frontmatter is read by YAML as null, not a map'
    return false
  end
  top = document.respond_to?(:root) ? document.root : document
  unless top.is_a?(Psych::Nodes::Mapping)
    kind = top.is_a?(Psych::Nodes::Sequence) ? 'a list' : 'a scalar'
    violations << "frontmatter is read by YAML as #{kind}, not a map"
    return false
  end
  before = violations.length
  check_nodes(violations, top, '')
  violations.length == before
rescue Psych::SyntaxError => e
  violations << "frontmatter is not valid YAML: #{e.message.lines.first.to_s.strip}"
  false
end

def parse_data(violations, front)
  Psych.safe_load(front, permitted_classes: [], permitted_symbols: [], aliases: false)
rescue Psych::DisallowedClass => e
  type = e.message.sub(/\ATried to load unspecified class: /, '')
  violations << "YAML reads a value as #{type}, not a string; wrap it in double quotes"
  nil
rescue Psych::Exception => e
  violations << "frontmatter is not valid YAML: #{e.message.lines.first.to_s.strip}"
  nil
end

def check_string(violations, label, value, max)
  unless value.is_a?(String)
    violations << "#{label} is read by YAML as #{describe(value)}, not a string; wrap it in double quotes"
    return false
  end
  if max && value.length > max
    violations << "#{label} is #{value.length} characters, the limit is #{max}"
    return false
  end
  true
end

def check_name(violations, value, dir_name)
  return unless check_string(violations, 'name', value, MAX_NAME_LENGTH)

  if !NAME_PATTERN.match?(value)
    violations << "name '#{value}' is invalid: use lowercase letters, digits and single hyphens"
  elsif dir_name && value != dir_name
    violations << "name '#{value}' must equal the directory name '#{dir_name}'"
  end
end

def check_description(violations, value)
  return unless check_string(violations, 'description', value, MAX_DESCRIPTION_LENGTH)

  violations << 'description is empty' if value.empty?
  violations << 'description is blank' if !value.empty? && value.strip.empty?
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
    next if entry.is_a?(String)

    violations << "metadata key '#{key}' is read by YAML as #{describe(entry)}, not a string; wrap it in double quotes"
  end
end

def check_fields(violations, data, dir_name)
  data.each do |key, value|
    unless key.is_a?(String)
      violations << "field #{key.inspect} is read by YAML as #{describe(key)}, not a string; wrap it in double quotes"
      next
    end
    unless ALLOWED_FIELDS.include?(key)
      violations << "unsupported field '#{key}': use only #{ALLOWED_FIELDS.join(', ')}"
      next
    end
    case key
    when 'name' then check_name(violations, value, dir_name)
    when 'description' then check_description(violations, value)
    when 'compatibility' then check_string(violations, key, value, MAX_COMPATIBILITY_LENGTH)
    when 'metadata' then check_metadata(violations, value)
    else check_string(violations, key, value, nil)
    end
  end
  violations << 'name is missing' unless data.key?('name')
  violations << 'description is missing' unless data.key?('description')
end

usage unless ARGV.length.between?(1, 3)

begin
  bytes = File.binread(ARGV[0])
rescue SystemCallError => e
  warn "check-skills: #{ARGV[0]}: cannot read: #{e.message}"
  exit 2
end

violations = []
text = bytes.dup.force_encoding('UTF-8')
unless text.valid_encoding?
  violations << 'file is not valid UTF-8'
  report(violations)
end
if text.include?("\x00")
  violations << 'file contains a NUL byte'
  report(violations)
end

lines = frontmatter_lines(text)
if lines.nil?
  violations << 'frontmatter missing or not closed'
  report(violations)
end

check_characters(violations, lines)
report(violations) unless violations.empty?

front = lines.join("\n") + "\n"
report(violations) unless parse_ast(violations, front)

data = parse_data(violations, front)
report(violations) unless data

unless data.is_a?(Hash)
  violations << "frontmatter is read by YAML as #{describe(data)}, not a map"
  report(violations)
end

expected = top_level_lines(lines)
if data.length != expected
  violations << "frontmatter has #{expected} top-level #{expected == 1 ? 'line' : 'lines'} but YAML reads #{data.length} #{data.length == 1 ? 'key' : 'keys'}"
end
check_fields(violations, data, ARGV[2])
report(violations)
