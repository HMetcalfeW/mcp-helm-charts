#!/usr/bin/env bash
#
# check-skills.sh — Check the repo's agent skills against the Agent Skills format.
#
# Canonical skills live in <ROOT>/.agents/skills/<name>/SKILL.md (Codex reads them
# there). Claude Code reads <ROOT>/.claude/skills/<name>, which must be a relative
# symlink to ../../.agents/skills/<name>.
#
# The bash rules use no YAML parser (bash 3.2, no yq). They accept a restricted frontmatter
# that Claude Code and Codex parse the same way: top-level `key: value` lines, `name` and
# `description` on one line, and values that are either double-quoted or plain scalars that
# cannot be misread. Valid YAML outside that subset, such as a block-scalar description, is
# rejected, and the message says what to change. These rules give the actionable messages
# and are a best-effort fallback; they are not a YAML parser. Links inside a SKILL.md body
# are not checked.
#
# Usage:
#   scripts/check-skills.sh [ROOT]      ROOT defaults to the repository root
#
# When `ruby` is on PATH, scripts/check-skills-yaml.rb (Ruby's Psych) is the authoritative
# validator of each frontmatter: a SKILL.md passes only if the bash rules and Psych both
# accept it. Without ruby the cross-check is skipped with a warning; set
# CHECK_SKILLS_REQUIRE_YAML=1 to make that an error (CI does).
#
# Output: one `check-skills: <path>: <message>` line on stderr per violation.
# Exit:   0 all skills OK; 1 one or more violations; 2 bad usage.
#         Zero skills is an error, so a deleted skills directory cannot pass.

set -uo pipefail

MAX_NAME_LENGTH=64
MAX_DESCRIPTION_LENGTH=1024
MAX_COMPATIBILITY_LENGTH=500
MAX_SKILL_LINES=500 # SKILL.md must have fewer lines than this
NAME_PATTERN='^[a-z0-9]+(-[a-z0-9]+)*$'
KEY_PATTERN='^([A-Za-z0-9_-]+):($|[[:space:]].*)$'
METADATA_LINE_PATTERN='^( +)([A-Za-z0-9_-]+):[[:space:]]+(.+)$'
BLOCK_SCALAR_PATTERN='^[|>][-+0-9]*$'
# YAML plain scalars that are not strings: booleans, null, numbers
YAML_NON_STRING_WORD_PATTERN='^(true|false|yes|no|on|off|null|~|y|n)$'
YAML_NON_STRING_NUMBER_PATTERN='^[-+]?([0-9][0-9_]*(\.[0-9_]*)?|\.[0-9_]+)([eE][-+]?[0-9]+)?$|^0x[0-9a-fA-F_]+$|^0o[0-7_]+$|^[-+]?0b[01_]+$|^[-+]?\.(inf|nan)$'
# YAML 1.1 sexagesimal numbers (1:20) and timestamps (dates and date-times)
YAML_NON_STRING_SEXAGESIMAL_PATTERN='^[-+]?[0-9][0-9_]*(:[0-9]+)+(\.[0-9_]*)?$'
YAML_NON_STRING_TIMESTAMP_PATTERN='^[0-9]{4}-[0-9]{1,2}-[0-9]{1,2}$|^[0-9]{4}-[0-9]{1,2}-[0-9]{1,2}([t]|[[:space:]]+)[0-9]{1,2}:[0-9]{2}:[0-9]{2}(\.[0-9]*)?([[:space:]]*(z|[-+][0-9]{1,2}(:[0-9]{2})?))?$'
# Valid YAML double-quoted escapes; anything else after a backslash is rejected
YAML_ESCAPE_SED='s/\\(x[0-9A-Fa-f]{2}|u[0-9A-Fa-f]{4}|U[0-9A-Fa-f]{8}|[0abtnvfre "\/\\N_LP]|	)//g'

BACKSLASH=$'\\'
VIOLATIONS=0
CURRENT_FILE=""
HAVE_RUBY=0
YAML_HELPER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/check-skills-yaml.rb"

violation() {
  local path="$1" message="$2"
  echo "check-skills: ${path}: ${message}" >&2
  VIOLATIONS=$((VIOLATIONS + 1))
}

usage() {
  echo "usage: check-skills.sh [ROOT]" >&2
  exit 2
}

# trim leading and trailing whitespace of $1 into TRIMMED
TRIMMED=""
trim() {
  local v="$1"
  v="${v#"${v%%[![:space:]]*}"}"
  v="${v%"${v##*[![:space:]]}"}"
  TRIMMED="$v"
}

# strip one pair of matching surrounding quotes from $1 into UNQUOTED
UNQUOTED=""
unquote() {
  local v="$1"
  UNQUOTED="$v"
  if [[ ${#v} -ge 2 ]]; then
    case "$v" in
      \"*\") UNQUOTED="${v:1:${#v}-2}" ;;
      \'*\') UNQUOTED="${v:1:${#v}-2}" ;;
    esac
  fi
}

# Succeeds when YAML would read the plain scalar $1 as a boolean, null or number.
yaml_reads_as_non_string() {
  local lower
  lower="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
  [[ "$lower" =~ $YAML_NON_STRING_WORD_PATTERN ]] && return 0
  [[ "$lower" =~ $YAML_NON_STRING_NUMBER_PATTERN ]] && return 0
  [[ "$lower" =~ $YAML_NON_STRING_SEXAGESIMAL_PATTERN ]] && return 0
  [[ "$lower" =~ $YAML_NON_STRING_TIMESTAMP_PATTERN ]] && return 0
  return 1
}

# check_chars LABEL RAW: RAW is the value exactly as written after "key:", before any
# trimming. Control characters are never allowed. A tab is allowed only inside double
# quotes, because YAML rejects it as indentation and many parsers choke on it in plain
# scalars. Reports a violation and returns 1 when RAW breaks either rule.
check_chars() {
  local label="$1" raw="$2" detabbed first
  detabbed="${raw//$'\t'/}"
  if [[ "$detabbed" == *[[:cntrl:]]* ]]; then
    violation "$CURRENT_FILE" "${label} contains a control character"
    return 1
  fi
  trim "$raw"
  first="${TRIMMED:0:1}"
  if [[ "$first" != '"' && "$raw" == *$'\t'* ]]; then
    violation "$CURRENT_FILE" "${label} is a plain scalar containing a tab; use spaces or double quotes"
    return 1
  fi
  return 0
}

# check_scalar LABEL RAW MAXLEN: the restricted one-line scalar rule. RAW is the value
# after "key:", trimmed. It must be a double-quoted string with valid YAML escapes, or a
# plain scalar YAML reads as a string. Reports a violation and returns 1 when it is not.
check_scalar() {
  local label="$1" raw="$2" maxlen="$3"
  local value="$raw" first="${raw:0:1}" inner unescaped

  if [[ "$raw" =~ $BLOCK_SCALAR_PATTERN ]]; then
    violation "$CURRENT_FILE" "${label} uses a block scalar; put it on one line in double quotes"
    return 1
  fi
  if [[ -z "$raw" ]]; then
    violation "$CURRENT_FILE" "${label} is empty"
    return 1
  fi
  if [[ "$first" == '"' ]]; then
    if [[ ${#raw} -lt 2 || "${raw: -1}" != '"' ]]; then
      violation "$CURRENT_FILE" "${label} has an opening double quote but no closing one on the same line"
      return 1
    fi
    inner="${raw:1:${#raw}-2}"
    unescaped="$(printf '%s' "$inner" | sed -E -e "$YAML_ESCAPE_SED")"
    if [[ "$unescaped" == *'"'* ]]; then
      violation "$CURRENT_FILE" "${label} has an unescaped double quote inside the quotes"
      return 1
    fi
    if [[ "$unescaped" == *"$BACKSLASH"* ]]; then
      violation "$CURRENT_FILE" "${label} has a stray backslash or invalid escape inside the quotes"
      return 1
    fi
    value="$inner"
    if [[ -z "$value" ]]; then
      violation "$CURRENT_FILE" "${label} is empty"
      return 1
    fi
  else
    case "$first" in
      '-' | '?' | ':' | ',' | '[' | ']' | '{' | '}' | '#' | '&' | '*' | '!' | '|' | '>' | "'" | '%' | '@' | '`')
        violation "$CURRENT_FILE" "${label} starts with the YAML indicator '${first}'; wrap it in double quotes"
        return 1
        ;;
    esac
    if [[ "$raw" == *': '* || "$raw" == *: || "$raw" == *' #'* ]]; then
      violation "$CURRENT_FILE" "${label} is a plain scalar containing ': ', ' #' or a trailing ':'; wrap it in double quotes"
      return 1
    fi
    if yaml_reads_as_non_string "$raw"; then
      violation "$CURRENT_FILE" "${label} is a plain scalar that YAML reads as a boolean, null or number; wrap it in double quotes"
      return 1
    fi
  fi
  if [[ -n "$maxlen" && ${#value} -gt $maxlen ]]; then
    violation "$CURRENT_FILE" "${label} is ${#value} characters, the limit is ${maxlen}"
    return 1
  fi
  return 0
}

# check_name DIRNAME RAW
check_name() {
  local dirname="$1" raw="$2" value
  if [[ "$raw" =~ $BLOCK_SCALAR_PATTERN ]]; then
    violation "$CURRENT_FILE" "name uses a block scalar; put it on one line"
    return
  fi
  unquote "$raw"
  value="$UNQUOTED"
  if [[ -z "$value" ]]; then
    violation "$CURRENT_FILE" "name is empty"
  elif [[ ${#value} -gt $MAX_NAME_LENGTH ]]; then
    violation "$CURRENT_FILE" "name '${value}' is ${#value} characters, the limit is ${MAX_NAME_LENGTH}"
  elif ! [[ "$value" =~ $NAME_PATTERN ]]; then
    violation "$CURRENT_FILE" "name '${value}' is invalid: use lowercase letters, digits and single hyphens"
  elif [[ "$value" == "$raw" ]] && yaml_reads_as_non_string "$raw"; then
    violation "$CURRENT_FILE" "name '${value}' is a plain scalar that YAML reads as a boolean, null or number; wrap it in double quotes"
  elif [[ "$value" != "$dirname" ]]; then
    violation "$CURRENT_FILE" "name '${value}' must equal the directory name '${dirname}'"
  fi
}

# Checks SKILL.md: line count, frontmatter shape, fields, name and description.
check_skill_file() {
  local skill="$1" file="$2" relfile="$3"
  local -a lines=()
  local line n=0 i close=-1
  CURRENT_FILE="$relfile"

  if command -v iconv >/dev/null 2>&1 && ! iconv -f UTF-8 -t UTF-8 <"$file" >/dev/null 2>&1; then
    violation "$relfile" "file is not valid UTF-8"
    return
  fi

  while IFS= read -r line || [[ -n "$line" ]]; do
    lines[n]="$line"
    n=$((n + 1))
  done <"$file"

  if [[ $n -ge $MAX_SKILL_LINES ]]; then
    violation "$relfile" "too long: ${n} lines, the limit is fewer than ${MAX_SKILL_LINES}; move detail to references/"
  fi

  if [[ $n -eq 0 || "${lines[0]%$'\r'}" != "---" ]]; then
    violation "$relfile" "frontmatter missing: line 1 must be ---"
    return
  fi
  for ((i = 1; i < n; i++)); do
    if [[ "${lines[i]%$'\r'}" == "---" ]]; then
      close=$i
      break
    fi
  done
  if [[ $close -lt 0 ]]; then
    violation "$relfile" "frontmatter is not closed: no second --- line"
    return
  fi

  # Carriage returns and Unicode line separators change where a YAML parser sees a line
  # end, so they could hide a key inside what looks like a comment. Reject them outright.
  local separators=0
  for ((i = 0; i <= close; i++)); do
    if [[ "${lines[i]}" == *$'\r'* ]]; then
      violation "$relfile" "frontmatter line $((i + 1)) contains a carriage return (CR); use LF line endings"
      separators=1
    fi
    if [[ "${lines[i]}" == *$'\xe2\x80\xa8'* || "${lines[i]}" == *$'\xe2\x80\xa9'* || "${lines[i]}" == *$'\xc2\x85'* ]]; then
      violation "$relfile" "frontmatter line $((i + 1)) contains a Unicode line separator (U+0085, U+2028 or U+2029)"
      separators=1
    fi
  done
  if [[ $separators -eq 1 ]]; then
    return
  fi

  local key rest rest_raw current="" keys=" " bad_fields=" " metadata_keys=" " metadata_indent=""
  local name_present=0 desc_present=0 metadata_children=0 metadata_present=0
  for ((i = 1; i < close; i++)); do
    line="${lines[i]}"
    trim "$line"
    if [[ -z "$TRIMMED" || "$TRIMMED" == '#'* ]]; then
      if [[ "$line" == *[[:cntrl:]]* ]]; then
        violation "$relfile" "frontmatter line $((i + 1)): comment or blank line contains a control character"
      fi
      continue
    fi
    if [[ "$line" == [[:space:]]* ]]; then
      if [[ -z "$current" ]]; then
        violation "$relfile" "frontmatter line $((i + 1)): indented line with no key above it"
      elif [[ "$current" == "metadata" ]]; then
        if [[ "$line" =~ $METADATA_LINE_PATTERN ]]; then
          local indent="${BASH_REMATCH[1]}"
          key="${BASH_REMATCH[2]}"
          rest_raw="${BASH_REMATCH[3]}"
          metadata_children=$((metadata_children + 1))
          if [[ -z "$metadata_indent" ]]; then
            metadata_indent="$indent"
          elif [[ "$indent" != "$metadata_indent" ]]; then
            violation "$relfile" "metadata line $((i + 1)) is indented differently from the first entry; every entry needs the same indent"
          fi
          if [[ "$metadata_keys" == *" ${key} "* ]]; then
            violation "$relfile" "frontmatter line $((i + 1)): duplicate field '${key}' in metadata"
          else
            metadata_keys="${metadata_keys}${key} "
          fi
          if check_chars "metadata key '${key}'" "$rest_raw"; then
            trim "$rest_raw"
            check_scalar "metadata key '${key}'" "$TRIMMED" "" || true
          fi
        else
          violation "$relfile" "metadata line $((i + 1)) must be a space-indented 'key: value' line"
        fi
      elif [[ "$bad_fields" != *" ${current} "* ]]; then
        violation "$relfile" "${current} must be on one line (frontmatter line $((i + 1)) continues it)"
        bad_fields="${bad_fields}${current} "
      fi
      continue
    fi
    if ! [[ "$line" =~ $KEY_PATTERN ]]; then
      violation "$relfile" "frontmatter line $((i + 1)): expected a top-level 'key: value' line"
      current=""
      continue
    fi
    key="${BASH_REMATCH[1]}"
    rest_raw="${BASH_REMATCH[2]}"
    trim "$rest_raw"
    rest="$TRIMMED"
    current="$key"
    if [[ "$rest_raw" == $'\t'* ]]; then
      violation "$relfile" "frontmatter line $((i + 1)): use a space, not a tab, after '${key}:'"
    elif [[ "$key" != "metadata" ]] && ! check_chars "$key" "$rest_raw"; then
      bad_fields="${bad_fields}${key} "
      case "$key" in
        name) name_present=1 ;;
        description) desc_present=1 ;;
      esac
      continue
    fi
    case "$key" in
      name | description | license | compatibility | metadata | allowed-tools) ;;
      *)
        violation "$relfile" "unsupported field '${key}': use only name, description, license, compatibility, metadata, allowed-tools"
        bad_fields="${bad_fields}${key} "
        continue
        ;;
    esac
    if [[ "$keys" == *" ${key} "* ]]; then
      violation "$relfile" "frontmatter line $((i + 1)): duplicate field '${key}'"
      bad_fields="${bad_fields}${key} "
      continue
    fi
    keys="${keys}${key} "
    case "$key" in
      name)
        name_present=1
        check_name "$skill" "$rest"
        ;;
      description)
        desc_present=1
        check_scalar "description" "$rest" "$MAX_DESCRIPTION_LENGTH" || bad_fields="${bad_fields}description "
        ;;
      compatibility)
        check_scalar "compatibility" "$rest" "$MAX_COMPATIBILITY_LENGTH" || bad_fields="${bad_fields}compatibility "
        ;;
      license | allowed-tools)
        check_scalar "$key" "$rest" "" || bad_fields="${bad_fields}${key} "
        ;;
      metadata)
        metadata_present=1
        if [[ -n "$rest" ]]; then
          violation "$relfile" "metadata must be an indented block map of 'key: value' lines, not an inline value"
          bad_fields="${bad_fields}metadata "
        fi
        ;;
    esac
  done

  if [[ $name_present -ne 1 ]]; then
    violation "$relfile" "name is missing"
  fi
  if [[ $desc_present -ne 1 ]]; then
    violation "$relfile" "description is missing"
  fi
  if [[ $metadata_present -eq 1 && $metadata_children -eq 0 && "$bad_fields" != *" metadata "* ]]; then
    violation "$relfile" "metadata must be an indented block map of 'key: value' lines; it has none"
  fi
}

# Parses one SKILL.md with Psych through the Ruby helper. Every line the helper prints
# is already in `check-skills: <path>: <message>` form.
check_yaml() {
  local file="$1" relfile="$2" skill="$3" output status line
  [[ "$HAVE_RUBY" -eq 1 ]] || return 0
  output="$(ruby "$YAML_HELPER" "$file" "$relfile" "$skill" 2>&1)" && status=0 || status=$?
  [[ "$status" -ne 0 ]] || return 0
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    echo "$line" >&2
    VIOLATIONS=$((VIOLATIONS + 1))
  done <<<"$output"
}

# Dot-entries such as .hidden/ would skip every other check, so they are not allowed.
check_hidden_entries() {
  local root="$1" dir entry
  for dir in ".agents/skills" ".claude/skills"; do
    for entry in "${root}/${dir}"/.[!.]* "${root}/${dir}"/..?*; do
      [[ -e "$entry" || -L "$entry" ]] || continue
      violation "${dir}/${entry##*/}" "hidden entry not allowed: skills directories hold only <name> entries"
    done
  done
}

# Checks that .claude/skills/<skill> is the exact relative link and reaches SKILL.md.
check_link() {
  local root="$1" skill="$2"
  local link="${root}/.claude/skills/${skill}"
  local rel=".claude/skills/${skill}" want="../../.agents/skills/${skill}" target
  if [[ ! -e "$link" && ! -L "$link" ]]; then
    violation "$rel" "symlink missing: create it with ln -s ${want} ${rel}"
    return
  fi
  if [[ ! -L "$link" ]]; then
    violation "$rel" "symlink expected but found a real file or directory; replace the copy with a link to ${want}"
    return
  fi
  target="$(readlink "$link")"
  if [[ "$target" != "$want" ]]; then
    violation "$rel" "symlink target is '${target}', want '${want}'"
    return
  fi
  if [[ ! -f "${link}/SKILL.md" ]]; then
    violation "$rel" "symlink does not reach SKILL.md"
  fi
}

# Every entry under .claude/skills/ needs a canonical skill of the same name.
check_orphans() {
  local root="$1" entry name
  local dir="${root}/.claude/skills"
  [[ -d "$dir" ]] || return 0
  for entry in "$dir"/* "$dir"/.[!.]*; do
    [[ -e "$entry" || -L "$entry" ]] || continue
    name="${entry##*/}"
    if [[ ! -d "${root}/.agents/skills/${name}" ]]; then
      violation ".claude/skills/${name}" "orphan: no matching skill in .agents/skills/${name}"
    fi
  done
}

main() {
  if [[ $# -gt 1 ]]; then
    usage
  fi
  local root
  if [[ $# -eq 1 ]]; then
    root="$1"
  else
    root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  fi
  if [[ ! -d "$root" ]]; then
    echo "check-skills: ${root}: not a directory" >&2
    exit 2
  fi

  local skills_dir="${root}/.agents/skills" dir skill count=0
  if command -v ruby >/dev/null 2>&1; then
    HAVE_RUBY=1
  elif [[ "${CHECK_SKILLS_REQUIRE_YAML:-}" == "1" ]]; then
    violation "ruby" "ruby not found, YAML cross-check required (CHECK_SKILLS_REQUIRE_YAML=1)"
  else
    echo "check-skills: ruby not found, YAML cross-check skipped" >&2
  fi
  if [[ -L "${root}/.claude" ]]; then
    violation ".claude" "symlink not allowed: it must be a real directory"
  fi
  if [[ -L "${root}/.claude/skills" ]]; then
    violation ".claude/skills" "symlink not allowed: it must be a real directory"
  fi
  if [[ -L "${root}/.agents" ]]; then
    violation ".agents" "symlink not allowed: it must be a real directory"
  fi
  if [[ -L "$skills_dir" ]]; then
    violation ".agents/skills" "symlink not allowed: it must be a real directory"
  fi
  for dir in "$skills_dir"/*/; do
    dir="${dir%/}"
    [[ -d "$dir" ]] || continue
    skill="${dir##*/}"
    count=$((count + 1))
    if [[ -L "$dir" ]]; then
      violation ".agents/skills/${skill}" "symlink not allowed: a canonical skill must be a real directory"
    fi
    if [[ -L "${dir}/SKILL.md" ]]; then
      violation ".agents/skills/${skill}/SKILL.md" "symlink not allowed: SKILL.md must be a real file"
    fi
    if [[ -f "${dir}/SKILL.md" ]]; then
      local before="$VIOLATIONS"
      check_skill_file "$skill" "${dir}/SKILL.md" ".agents/skills/${skill}/SKILL.md"
      if [[ "$VIOLATIONS" -eq "$before" ]]; then
        check_yaml "${dir}/SKILL.md" ".agents/skills/${skill}/SKILL.md" "$skill"
      fi
    else
      violation ".agents/skills/${skill}" "missing SKILL.md"
    fi
    check_link "$root" "$skill"
  done
  if [[ $count -eq 0 ]]; then
    violation ".agents/skills" "no skills found"
  fi
  check_hidden_entries "$root"
  check_orphans "$root"

  if [[ $VIOLATIONS -gt 0 ]]; then
    exit 1
  fi
  echo "check-skills: ${count} skills OK"
}

main "$@"
