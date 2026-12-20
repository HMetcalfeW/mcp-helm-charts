#!/usr/bin/env bash
#
# check-skills.sh — Check the repo's agent skills against the Agent Skills format.
#
# Canonical skills live in <ROOT>/.agents/skills/<name>/SKILL.md (Codex reads them
# there). Claude Code reads <ROOT>/.claude/skills/<name>, which must be a relative
# symlink to ../../.agents/skills/<name>.
#
# This script checks the directory structure and the symlinks. The content of each
# SKILL.md (frontmatter, name, description, line limit, unsafe characters) is checked by
# scripts/check-skills-yaml.rb with Ruby's YAML parser, which is required: ruby ships with
# macOS, and on Debian or Ubuntu `apt install ruby` installs it. Links inside a SKILL.md
# body are not checked.
#
# Usage:
#   scripts/check-skills.sh [ROOT]      ROOT defaults to the repository root
#
# Output: one `check-skills: <path>: <message>` line on stderr per violation.
# Exit:   0 all skills OK; 1 one or more violations or ruby missing; 2 bad usage.
#         Zero skills is an error, so a deleted skills directory cannot pass.

set -uo pipefail
export LC_ALL=C # globbing and sorting must not depend on the caller's locale

VIOLATIONS=0
SKILLS_TO_VALIDATE=()
YAML_VALIDATOR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/check-skills-yaml.rb"

violation() {
  local path="$1" message="$2"
  echo "check-skills: ${path}: ${message}" >&2
  VIOLATIONS=$((VIOLATIONS + 1))
}

# reject_symlink PATH SHOWN WHY: a violation when PATH is a symlink
reject_symlink() {
  local path="$1" shown="$2" why="$3"
  if [[ -L "$path" ]]; then
    violation "$shown" "symlink not allowed: ${why}"
  fi
}

# Checks that .claude/skills/<skill> is the exact relative link and reaches SKILL.md.
check_link() {
  local root="$1" skill="$2"
  local link="${root}/.claude/skills/${skill}"
  local rel=".claude/skills/${skill}" want="../../.agents/skills/${skill}" target
  if [[ ! -e "$link" && ! -L "$link" ]]; then
    violation "$rel" "symlink missing: create it with ln -s ${want} ${rel}"
  elif [[ ! -L "$link" ]]; then
    violation "$rel" "symlink expected but found a real file or directory; replace the copy with a link to ${want}"
  elif [[ "$(readlink "$link")" != "$want" ]]; then
    target="$(readlink "$link")"
    violation "$rel" "symlink target is '${target}', want '${want}'"
  elif [[ ! -f "${link}/SKILL.md" ]]; then
    violation "$rel" "symlink does not reach SKILL.md"
  fi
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

# Every entry under .claude/skills/ needs a canonical skill of the same name.
check_orphans() {
  local root="$1" entry name
  [[ -d "${root}/.claude/skills" ]] || return 0
  for entry in "${root}/.claude/skills"/*; do
    [[ -e "$entry" || -L "$entry" ]] || continue
    name="${entry##*/}"
    if [[ ! -d "${root}/.agents/skills/${name}" ]]; then
      violation ".claude/skills/${name}" "orphan: no matching skill in .agents/skills/${name}"
    fi
  done
}

# Checks one canonical skill directory and queues its SKILL.md for the Ruby validator.
check_skill_dir() {
  local root="$1" dir="$2" skill="$3" found
  reject_symlink "$dir" ".agents/skills/${skill}" "a canonical skill must be a real directory"
  reject_symlink "${dir}/SKILL.md" ".agents/skills/${skill}/SKILL.md" "SKILL.md must be a real file"
  while IFS= read -r found; do
    violation ".agents/skills/${skill}/${found#"${dir}"/}" "symlink not allowed: a skill directory holds real files only"
  done < <(find "$dir" -type l)
  if [[ -f "${dir}/SKILL.md" ]]; then
    SKILLS_TO_VALIDATE+=("$skill")
  else
    violation ".agents/skills/${skill}" "missing SKILL.md"
  fi
  check_link "$root" "$skill"
}

main() {
  if [[ $# -gt 1 ]]; then
    echo "usage: check-skills.sh [ROOT]" >&2
    exit 2
  fi
  local root="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
  if [[ ! -d "$root" ]]; then
    echo "check-skills: ${root}: not a directory" >&2
    exit 2
  fi
  if ! command -v ruby >/dev/null 2>&1; then
    echo "check-skills: ruby not found: skill frontmatter is validated with Ruby's YAML parser; ruby ships with macOS, and 'apt install ruby' installs it on Debian and Ubuntu" >&2
    exit 1
  fi

  local dir count=0 output
  reject_symlink "${root}/.agents" ".agents" "it must be a real directory"
  reject_symlink "${root}/.agents/skills" ".agents/skills" "it must be a real directory"
  reject_symlink "${root}/.claude" ".claude" "it must be a real directory"
  reject_symlink "${root}/.claude/skills" ".claude/skills" "it must be a real directory"
  for dir in "${root}/.agents/skills"/*/; do
    dir="${dir%/}"
    [[ -d "$dir" ]] || continue
    count=$((count + 1))
    check_skill_dir "$root" "$dir" "${dir##*/}"
  done
  if [[ $count -eq 0 ]]; then
    violation ".agents/skills" "no skills found"
  fi
  check_hidden_entries "$root"
  check_orphans "$root"

  if [[ ${#SKILLS_TO_VALIDATE[@]} -gt 0 ]] && ! output="$(ruby "$YAML_VALIDATOR" "$root" "${SKILLS_TO_VALIDATE[@]}" 2>&1)"; then
    echo "$output" >&2
    VIOLATIONS=$((VIOLATIONS + $(printf '%s\n' "$output" | grep -c .)))
  fi

  if [[ $VIOLATIONS -gt 0 ]]; then
    exit 1
  fi
  echo "check-skills: ${count} skills OK"
}

main "$@"
