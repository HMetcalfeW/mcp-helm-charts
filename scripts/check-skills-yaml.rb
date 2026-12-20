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
# For each NAME it checks every regular file under ROOT/.agents/skills/NAME/ for valid UTF-8,
# no NUL, no CR and no control, invisible or line-separator characters (tab and LF allowed).
# It also checks SKILL.md against the Agent Skills format: fewer than 500 lines, a frontmatter
# that is a map of strings with only the allowed fields, and a `name` that equals NAME.
# Output: one `check-skills: <path>: <message>` line on stderr per violation.
# Exit:   0 all valid; 1 one or more violations; 2 bad usage.
#
# Compatible with Ruby 2.6 (Psych 3.1) and later.

require 'yaml'

ALLOWED_FIELDS = %w[name description license compatibility metadata allowed-tools].freeze
NAME_PATTERN = /\A[a-z0-9]+(-[a-z0-9]+)*\z/.freeze
# Control (Cc, includes tab, CR and the C1 controls), format (Cf: bidi overrides, zero-width),
# line and paragraph separators (Zl, Zp), private-use (Co) and default-ignorable characters
# (variation selectors, tag characters, Hangul fillers and the like).
UNSAFE_SOURCE = '[\p{Cc}\p{Cf}\p{Zl}\p{Zp}\p{Co}\p{Default_Ignorable_Code_Point}]'
UNSAFE_CHARACTER = Regexp.new(UNSAFE_SOURCE)
INVISIBLE_ONLY = Regexp.new("\\A(?:#{UNSAFE_SOURCE}|[\\p{Z}\\s\u2800])*\\z") # U+2800 is a blank Braille cell
# Plain scalars that some YAML version reads as null, bool, int or float (YAML 1.2 core schema,
# and y/n from YAML 1.1). Psych reads a few of them as strings, so they are rejected here to get
# the same answer from every tool.
YAML12_NON_STRING = /\A(?:|[yYnN]|~|[Nn]ull|NULL|[Tt]rue|TRUE|[Ff]alse|FALSE|[-+]?[0-9]+|0o[0-7]+|0x[0-9a-fA-F]+|[-+]?(?:\.[0-9]+|[0-9]+(?:\.[0-9]*)?)(?:[eE][-+]?[0-9]+)?|[-+]?\.(?:inf|Inf|INF)|\.(?:nan|NaN|NAN))\z/.freeze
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

# The lines between the two --- lines, or nil if a delimiter is missing.
def frontmatter_lines(text)
  lines = text.split("\n", -1)
  return nil unless lines.first == '---'

  closing = (1...lines.length).find { |index| lines[index] == '---' }
  closing && lines[1...closing]
end

# Raw-text rules for every line of every file. They matter most where no parser reads: comments
# and the SKILL.md body, which a reviewer sees rendered but a model reads raw.
def scan_lines(text)
  text.split("\n", -1).each_with_index.map do |line, index|
    if line.include?("\r")
      "line #{index + 1} contains a carriage return (CR); use LF line endings"
    elsif (char = line.delete("\t")[UNSAFE_CHARACTER])
      "line #{index + 1} contains a line separator, control or invisible character (#{codepoint(char)})"
    end
  end.compact
end

# Reads a file; returns its text (nil when unusable) and the violations found in it.
def read_checked(file)
  text = File.binread(file).force_encoding('UTF-8')
  return [nil, ['file is not valid UTF-8']] unless text.valid_encoding?
  return [nil, ['file contains a NUL byte']] if text.include?("\x00")

  [text, scan_lines(text)]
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
  when Psych::Nodes::Scalar
    if node.plain && YAML12_NON_STRING.match?(node.value)
      violations << "plain scalar #{node.value.inspect} is read as null, a boolean or a number by some YAML versions; wrap it in double quotes"
    end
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
    elsif key == '<<'
      violations << 'YAML merge keys (<<) are not allowed in frontmatter'
    elsif seen[key]
      violations << "duplicate key #{key.inspect} #{path.empty? ? 'at the top level' : "in #{path}"}"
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
def check_string(violations, label, value, limit = LIMITS[label])
  unless value.is_a?(String)
    violations << "#{label} is read by YAML as #{describe(value)}, not a string; wrap it in double quotes"
    return false
  end
  if limit && value.length > limit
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
    next unless check_string(violations, "metadata key #{key.inspect}", key, 64)

    check_string(violations, "metadata value for #{key.inspect}", entry)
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
    violations << "name #{value.inspect} is invalid: use lowercase letters, digits and single hyphens"
  elsif value != dir_name
    violations << "name #{value.inspect} must equal the directory name #{dir_name.inspect}"
  end
end

def check_fields(violations, data, dir_name)
  data.each do |key, value|
    if !key.is_a?(String)
      violations << "field #{key.inspect} is read by YAML as #{describe(key)}, not a string; wrap it in double quotes"
    elsif !ALLOWED_FIELDS.include?(key)
      violations << "unsupported field #{key.inspect}: use only #{ALLOWED_FIELDS.join(', ')}"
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
  text, violations = read_checked(file)
  return violations unless text && violations.empty?

  line_count = text.count("\n") + (text.end_with?("\n") ? 0 : 1)
  if line_count >= MAX_SKILL_LINES
    violations << "too long: #{line_count} lines, the limit is fewer than #{MAX_SKILL_LINES}; move detail to references/"
  end
  lines = frontmatter_lines(text)
  return violations << 'frontmatter missing or not closed' unless lines

  parse_errors = []
  data = parse_frontmatter(parse_errors, lines.join("\n") + "\n")
  return violations + parse_errors unless data.is_a?(Hash)

  expected = top_level_line_count(lines)
  if data.length != expected
    violations << "frontmatter has #{expected} top-level #{expected == 1 ? 'line' : 'lines'} but YAML reads #{data.length} #{data.length == 1 ? 'key' : 'keys'}"
  end
  check_fields(violations, data, dir_name)
  violations
end

# Output is ASCII only, so a hostile file or directory name cannot reach the terminal raw.
def print_violation(path, message)
  line = "check-skills: ".b + path.b + ": ".b + message.b # bytes: names may not be valid text
  warn line.gsub(/[^\x20-\x7E]/n) { |byte| format('\\x%02X', byte.ord) }
end

if ARGV.length < 2
  warn 'usage: check-skills-yaml.rb ROOT NAME...'
  exit 2
end

root = ARGV.shift
failed = false
ARGV.each do |name|
  skill = File.join(root, '.agents', 'skills', name)
  files = Dir.glob(File.join(skill, '**', '*'), File::FNM_DOTMATCH).sort.select { |f| File.file?(f) && !File.symlink?(f) }
  unless files.any? { |f| File.basename(f) == 'SKILL.md' } # exact name, even on a case-insensitive disk
    print_violation(".agents/skills/#{name}", 'missing SKILL.md')
    failed = true
  end
  files.each do |file|
    path = ".agents/skills/#{name}/#{file.sub("#{skill}/", '')}"
    begin
      violations = file == File.join(skill, 'SKILL.md') ? validate(file, name) : read_checked(file).last
    rescue SystemCallError => e
      violations = ["cannot read: #{e.message}"]
    end
    violations.each { |message| print_violation(path, message) }
    failed ||= !violations.empty?
  end
end
exit(failed ? 1 : 0)
