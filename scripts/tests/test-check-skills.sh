#!/usr/bin/env bash
#
# test-check-skills.sh — Regression tests for scripts/check-skills.sh.
#
# Every case builds its own skill tree under a mktemp directory, breaks one thing and
# asserts the exit code and the message. Fixture trees are never committed: Claude
# Code and Codex discover skills under .claude/skills and .agents/skills, so a checked-in
# broken tree could load as a real skill.
#
# Usage:
#   ./scripts/tests/test-check-skills.sh
#   /bin/bash scripts/tests/test-check-skills.sh      # bash 3.2 on macOS
#
# Optional, to run the tests against another copy of the checker:
#   CHECKER=/path/check-skills.sh
#

set -euo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECKER="${CHECKER:-${TESTS_DIR}/../check-skills.sh}"

SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/mcp-check-skills-tests.XXXXXX")"
FAILURES=0
CASE_NUM=0
trap 'rm -r "$SCRATCH"' EXIT

# ── Assertions ─────────────────────────────────────────────────────────────────
pass() { echo "  ok   $*"; }
bad()  { echo "  FAIL $*"; FAILURES=$((FAILURES + 1)); }

assert_eq() {
  local want="$1" got="$2" what="$3"
  if [[ "$got" == "$want" ]]; then pass "$what"; else bad "$what (want '${want}', got '${got}')"; fi
}

assert_contains() {
  local haystack="$1" needle="$2" what="$3"
  if [[ "$haystack" == *"$needle"* ]]; then pass "$what"; else bad "$what (missing '${needle}')"; fi
}

assert_not_contains() {
  local haystack="$1" needle="$2" what="$3"
  if [[ "$haystack" != *"$needle"* ]]; then pass "$what"; else bad "$what (found '${needle}')"; fi
}

# ── Fixture builders ───────────────────────────────────────────────────────────
TREE=""
OUT=""
RC=0

new_case() {
  CASE_NUM=$((CASE_NUM + 1))
  TREE="${SCRATCH}/case-${CASE_NUM}"
  mkdir -p "${TREE}/.agents/skills" "${TREE}/.claude/skills"
  echo ""
  echo "case ${CASE_NUM}: $*"
}

# n copies of a character, as one string
repeat_char() {
  printf '%*s' "$2" '' | tr ' ' "$1"
}

# write_skill_file FILE NAME [TOTAL_LINES]: a valid SKILL.md, padded to TOTAL_LINES
write_skill_file() {
  local file="$1" name="$2" total="${3:-0}" have=0
  {
    echo "---"
    echo "name: ${name}"
    echo 'description: "Use when testing the checker. Fixture skill."'
    echo "license: Apache-2.0"
    echo 'compatibility: "Any tool that reads Agent Skills."'
    echo "---"
    echo ""
    echo "# ${name}"
  } >"$file"
  have=8
  while [[ "$have" -lt "$total" ]]; do
    echo "filler line ${have}" >>"$file"
    have=$((have + 1))
  done
}

# add_skill NAME: canonical skill plus the exact relative link
add_skill() {
  local name="$1"
  mkdir -p "${TREE}/.agents/skills/${name}"
  write_skill_file "${TREE}/.agents/skills/${name}/SKILL.md" "$name"
  ln -s "../../.agents/skills/${name}" "${TREE}/.claude/skills/${name}"
}

# add_valid_tree: the three real skill names
add_valid_tree() {
  add_skill verify-upstream
  add_skill add-chart
  add_skill release-chart
}

skill_file() { echo "${TREE}/.agents/skills/$1/SKILL.md"; }

# set_skill_file NAME: replaces SKILL.md with stdin
set_skill_file() { cat >"$(skill_file "$1")"; }

run_check() {
  OUT="$("$BASH" "$CHECKER" "$@" 2>&1)" && RC=0 || RC=$?
}

expect_fail() {
  local needle="$1" what="$2"
  assert_eq 1 "$RC" "${what}: exit 1"
  assert_contains "$OUT" "$needle" "${what}: message"
}

# Cases that depend on the Psych cross-check need ruby. Without it they are skipped, unless
# CHECK_SKILLS_REQUIRE_YAML=1, where a missing ruby is a failure.
HAVE_RUBY=0
if command -v ruby >/dev/null 2>&1; then HAVE_RUBY=1; fi

# need_ruby: returns 1 (and records a skip or failure) when ruby is unavailable
need_ruby() {
  [[ "$HAVE_RUBY" -eq 1 ]] && return 0
  if [[ "${CHECK_SKILLS_REQUIRE_YAML:-}" == "1" ]]; then
    bad "ruby is required here (CHECK_SKILLS_REQUIRE_YAML=1) but is not on PATH"
  else
    echo "  skip needs ruby"
  fi
  return 1
}

# A directory with the tools the checker needs but no ruby, for the ruby-absent cases.
NO_RUBY_BIN="${SCRATCH}/no-ruby-bin"
mkdir -p "$NO_RUBY_BIN"
for tool in sed tr dirname readlink cat; do
  ln -s "$(command -v "$tool")" "${NO_RUBY_BIN}/${tool}"
done

# run_check_no_ruby REQUIRE ROOT: runs the checker with a PATH that has no ruby
run_check_no_ruby() {
  local require="$1"
  shift
  OUT="$(env "CHECK_SKILLS_REQUIRE_YAML=${require}" "PATH=${NO_RUBY_BIN}" "$BASH" "$CHECKER" "$@" 2>&1)" && RC=0 || RC=$?
}

# ── Positive cases ─────────────────────────────────────────────────────────────
new_case "valid tree with three skills"
add_valid_tree
run_check "$TREE"
assert_eq 0 "$RC" "exit 0"
assert_contains "$OUT" "check-skills: 3 skills OK" "reports the skill count"

new_case "all six portable fields, an indented metadata map and a references file"
add_skill add-chart
mkdir -p "${TREE}/.agents/skills/add-chart/references"
echo "detail" >"${TREE}/.agents/skills/add-chart/references/topic.md"
set_skill_file add-chart <<'EOF'
---
name: add-chart
description: "Use when adding a chart."
license: Apache-2.0
compatibility: "Needs network access."
metadata:
  author: the maintainer
  version: "1"
allowed-tools: Read Grep
---

# add-chart
EOF
run_check "$TREE"
assert_eq 0 "$RC" "exit 0"
assert_contains "$OUT" "1 skills OK" "reports one skill"

new_case "double-quoted description containing a colon and a space"
add_skill add-chart
set_skill_file add-chart <<'EOF'
---
name: add-chart
description: "Use when adding a chart: check upstream first # not a comment"
---
EOF
run_check "$TREE"
assert_eq 0 "$RC" "exit 0"

new_case "body with a horizontal rule and key: value lines after the frontmatter"
add_skill add-chart
set_skill_file add-chart <<'EOF'
---
name: add-chart
description: "Use when adding a chart."
---

Intro text.

---

when_to_use: this is body text, not frontmatter
name: not-the-skill-name
EOF
run_check "$TREE"
assert_eq 0 "$RC" "exit 0"

new_case "plain scalar description that cannot be misread"
add_skill add-chart
set_skill_file add-chart <<'EOF'
---
name: add-chart
description: Use when adding a chart, after verifying upstream facts
---
EOF
run_check "$TREE"
assert_eq 0 "$RC" "exit 0"

new_case "SKILL.md of 499 lines"
add_skill add-chart
write_skill_file "$(skill_file add-chart)" add-chart 499
assert_eq 499 "$(awk 'END {print NR}' "$(skill_file add-chart)")" "fixture has 499 lines"
run_check "$TREE"
assert_eq 0 "$RC" "exit 0"

new_case "description of exactly 1024 characters"
add_skill add-chart
{
  printf -- '---\nname: add-chart\ndescription: "%s"\n---\n' "$(repeat_char a 1024)"
} | set_skill_file add-chart
run_check "$TREE"
assert_eq 0 "$RC" "exit 0"

new_case "SKILL.md with CRLF line endings"
add_skill add-chart
printf -- '---\r\nname: add-chart\r\ndescription: "Use when adding a chart."\r\n---\r\n' | set_skill_file add-chart
run_check "$TREE"
assert_eq 0 "$RC" "exit 0"

# ── Negative cases: tree and file shape ────────────────────────────────────────
new_case "no .agents/skills directory"
rm -r "${TREE}/.agents" "${TREE}/.claude"
run_check "$TREE"
expect_fail "no skills found" "missing skills directory"

new_case "empty .agents/skills directory"
run_check "$TREE"
expect_fail "no skills found" "zero skills"

new_case "skill directory without SKILL.md"
add_valid_tree
rm "$(skill_file add-chart)"
run_check "$TREE"
expect_fail "missing SKILL.md" "no SKILL.md"
assert_contains "$OUT" "check-skills: .agents/skills/add-chart: missing SKILL.md" "message names the skill path"

new_case "no frontmatter"
add_skill add-chart
printf '# add-chart\nJust a body.\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "frontmatter missing: line 1 must be ---" "no frontmatter"

new_case "unterminated frontmatter"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: "Use when adding."\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "frontmatter is not closed" "unterminated frontmatter"

new_case "frontmatter line that is not key: value"
add_skill add-chart
set_skill_file add-chart <<'EOF'
---
name: add-chart
- stray item
description: "Use when adding."
---
EOF
run_check "$TREE"
expect_fail "expected a top-level 'key: value' line" "stray line"

new_case "duplicate field"
add_skill add-chart
set_skill_file add-chart <<'EOF'
---
name: add-chart
name: add-chart
description: "Use when adding."
---
EOF
run_check "$TREE"
expect_fail "duplicate field 'name'" "duplicate name"

new_case "name missing"
add_skill add-chart
printf -- '---\ndescription: "Use when adding."\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "name is missing" "name missing"

new_case "name as a block scalar"
add_skill add-chart
printf -- '---\nname: >\n  add-chart\ndescription: "Use when adding."\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "name uses a block scalar" "name block scalar"

new_case "name that is a date"
add_skill add-chart
printf -- '---\nname: 2024-01-01\ndescription: "Use when adding."\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "name '2024-01-01' is a plain scalar" "date name"

new_case "name with trailing whitespace is fine"
add_skill add-chart
printf -- '---\nname: add-chart   \ndescription: "Use when adding."\n---\n' | set_skill_file add-chart
run_check "$TREE"
assert_eq 0 "$RC" "exit 0"

new_case "name not equal to the directory name"
add_skill add-chart
printf -- '---\nname: release-chart\ndescription: "Use when adding."\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "must equal the directory name" "name mismatch"

for bad_name in Add-Chart add--chart -add add- "add_chart"; do
  new_case "name invalid: ${bad_name}"
  add_skill add-chart
  printf -- '---\nname: %s\ndescription: "Use when adding."\n---\n' "$bad_name" | set_skill_file add-chart
  run_check "$TREE"
  expect_fail "is invalid" "name '${bad_name}'"
done

new_case "name of 65 characters"
add_skill add-chart
long_name="$(repeat_char a 65)"
printf -- '---\nname: %s\ndescription: "Use when adding."\n---\n' "$long_name" | set_skill_file add-chart
run_check "$TREE"
expect_fail "name '${long_name}' is 65 characters" "65-character name"

# ── Negative cases: description ────────────────────────────────────────────────
new_case "description missing"
add_skill add-chart
printf -- '---\nname: add-chart\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "description is missing" "description missing"

new_case "description empty"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription:\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "description is empty" "empty description"

new_case "description empty quotes"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: ""\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "description is empty" "empty quoted description"

new_case "description as a block scalar"
add_skill add-chart
set_skill_file add-chart <<'EOF'
---
name: add-chart
description: >
  Use when adding a chart.
---
EOF
run_check "$TREE"
expect_fail "description uses a block scalar" "block scalar"

new_case "plain description continued on a second line"
add_skill add-chart
set_skill_file add-chart <<'EOF'
---
name: add-chart
description: Use when adding
  a chart.
---
EOF
run_check "$TREE"
expect_fail "description must be on one line" "multi-line plain description"

new_case "quoted description continued on a second line"
add_skill add-chart
set_skill_file add-chart <<'EOF'
---
name: add-chart
description: "Use when adding
  a chart."
---
EOF
run_check "$TREE"
expect_fail "description has an opening double quote" "multi-line quoted description"

new_case "description of 1025 characters"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: "%s"\n---\n' "$(repeat_char a 1025)" | set_skill_file add-chart
run_check "$TREE"
expect_fail "description is 1025 characters" "1025-character description"

new_case "unquoted description containing a colon and a space"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: Use when adding: a chart\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "description is a plain scalar containing ': ', ' #' or a trailing ':'" "plain scalar with ': '"

new_case "unquoted description containing a space and a hash"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: Use when adding # a chart\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "description is a plain scalar containing ': ', ' #' or a trailing ':'" "plain scalar with ' #'"

new_case "unquoted description starting with a YAML indicator"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: [adding] a chart\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "description starts with the YAML indicator" "leading indicator"

new_case "description with an unterminated double quote"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: "Use when adding\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "description has an opening double quote" "unterminated quote"

new_case "description with an unescaped double quote inside"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: "Use "when" adding"\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "unescaped double quote" "inner quote"

new_case "description whose closing quote is escaped by a trailing backslash"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: "Use when adding\\"\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "stray backslash" "escaped closing quote"

new_case "description with an invalid escape"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: "bad \\q escape"\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "invalid escape" "invalid escape"

new_case "description with valid escapes"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: "tab\\there \\"quoted\\" \\\\ \\x41 \\u00e9 \\n"\n---\n' | set_skill_file add-chart
run_check "$TREE"
assert_eq 0 "$RC" "exit 0"

new_case "description with a colon and a tab"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: foo:\tbar\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "description is a plain scalar containing a tab" "colon and tab"

for scalar in true False YES no On off null Null '~' 12 1.5 .5 1e3 0x1F 0b101 .inf \
  2024-01-01 2024-1-5 '2024-01-01T10:20:30Z' '2024-01-01 10:20:30' 1:20 12:30:45 -3; do
  new_case "description plain scalar YAML reads as non-string: ${scalar}"
  add_skill add-chart
  printf -- '---\nname: add-chart\ndescription: %s\n---\n' "$scalar" | set_skill_file add-chart
  run_check "$TREE"
  assert_eq 1 "$RC" "plain '${scalar}': exit 1"
  case "$scalar" in
    -*) assert_contains "$OUT" "description starts with the YAML indicator" "plain '${scalar}': message" ;;
    *) assert_contains "$OUT" "description is a plain scalar that YAML reads as a boolean, null or number" "plain '${scalar}': message" ;;
  esac
done

new_case "description plain scalars that are strings in YAML"
add_skill add-chart
for plain in "100% sure" "it's fine" "a:b" "2024-01-01 is a date" "1:20 and more" "v1.2.3" "0b101x"; do
  printf -- '---\nname: add-chart\ndescription: %s\n---\n' "$plain" | set_skill_file add-chart
  run_check "$TREE"
  assert_eq 0 "$RC" "plain '${plain}': exit 0"
done

new_case "description with a control character"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: a\001b\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "description contains a control character" "control character in plain scalar"

new_case "double-quoted description with a control character"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: "a\001b"\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "description contains a control character" "control character in quoted scalar"

new_case "plain description containing a tab"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: a\tb\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "description is a plain scalar containing a tab" "tab inside plain scalar"

new_case "plain description with only a trailing tab"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: foo\t\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "description is a plain scalar containing a tab" "trailing tab"

new_case "double-quoted description containing a tab"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: "a\tb"\n---\n' | set_skill_file add-chart
run_check "$TREE"
assert_eq 0 "$RC" "exit 0"

new_case "tab right after the key colon"
add_skill add-chart
printf -- '---\nname:\tadd-chart\ndescription: "Use when adding."\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "use a space, not a tab, after 'name:'" "tab after colon"

new_case "description plain scalars that merely start like numbers"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: 12 steps to add a chart\n---\n' | set_skill_file add-chart
run_check "$TREE"
assert_eq 0 "$RC" "exit 0"

new_case "quoted true is a string"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: "true"\n---\n' | set_skill_file add-chart
run_check "$TREE"
assert_eq 0 "$RC" "exit 0"

new_case "name that YAML reads as a number"
mkdir -p "${TREE}/.agents/skills/123" && ln -s "../../.agents/skills/123" "${TREE}/.claude/skills/123"
printf -- '---\nname: 123\ndescription: "Use when adding."\n---\n' >"${TREE}/.agents/skills/123/SKILL.md"
run_check "$TREE"
expect_fail "name '123' is a plain scalar" "numeric name"

new_case "name continued on a second line"
add_skill add-chart
set_skill_file add-chart <<'EOF'
---
name: add-chart
  extra
description: "Use when adding."
---
EOF
run_check "$TREE"
expect_fail "name must be on one line" "continued name"

new_case "name empty"
add_skill add-chart
printf -- '---\nname:\ndescription: "Use when adding."\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "name is empty" "empty name"

new_case "name empty quotes"
add_skill add-chart
printf -- '---\nname: ""\ndescription: "Use when adding."\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "name is empty" "empty quoted name"

new_case "indented line with no key above it"
add_skill add-chart
set_skill_file add-chart <<'EOF'
---
  orphan: line
name: add-chart
description: "Use when adding."
---
EOF
run_check "$TREE"
expect_fail "indented line with no key above it" "indented first line"

new_case "license that is not a valid scalar"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: "Use when adding."\nlicense: Apache: 2\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "license is a plain scalar containing ': ', ' #' or a trailing ':'" "license with colon and space"

new_case "license empty"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: "Use when adding."\nlicense:\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "license is empty" "empty license"

new_case "compatibility with an unclosed quote"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: "Use when adding."\ncompatibility: "x\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "compatibility has an opening double quote" "unclosed compatibility"

new_case "compatibility of 500 characters is accepted, 501 is not"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: "Use when adding."\ncompatibility: "%s"\n---\n' "$(repeat_char a 500)" | set_skill_file add-chart
run_check "$TREE"
assert_eq 0 "$RC" "500 characters: exit 0"
printf -- '---\nname: add-chart\ndescription: "Use when adding."\ncompatibility: "%s"\n---\n' "$(repeat_char a 501)" | set_skill_file add-chart
run_check "$TREE"
expect_fail "compatibility is 501 characters" "501-character compatibility"

new_case "license continued on a second line"
add_skill add-chart
set_skill_file add-chart <<'EOF'
---
name: add-chart
description: "Use when adding."
license: Apache-2.0
  more
---
EOF
run_check "$TREE"
expect_fail "license must be on one line" "continued license"

new_case "allowed-tools that is not a valid scalar"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: "Use when adding."\nallowed-tools: [Read\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "allowed-tools starts with the YAML indicator" "allowed-tools flow sequence"

new_case "metadata as an inline flow map"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: "Use when adding."\nmetadata: {a: [\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "metadata must be an indented block map" "inline metadata"

new_case "metadata with no entries"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: "Use when adding."\nmetadata:\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "metadata must be an indented block map" "empty metadata"

new_case "metadata entry that is not key: value"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: "Use when adding."\nmetadata:\n  - item\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "must be a space-indented 'key: value' line" "metadata list item"

new_case "metadata entry indented with a tab"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: "Use when adding."\nmetadata:\n\tauthor: x\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "must be a space-indented 'key: value' line" "metadata tab indent"

new_case "metadata entries with the same indent are accepted"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: "Use when adding."\nmetadata:\n    author: alice\n    version: "two"\n---\n' | set_skill_file add-chart
run_check "$TREE"
assert_eq 0 "$RC" "exit 0"

new_case "metadata second entry indented deeper than the first"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: "Use when adding."\nmetadata:\n  author: alice\n    version: two\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "indented differently from the first entry" "deeper metadata entry"

new_case "metadata second entry indented shallower than the first"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: "Use when adding."\nmetadata:\n    author: alice\n  version: two\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "indented differently from the first entry" "shallower metadata entry"

new_case "metadata with a duplicate key"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: "Use when adding."\nmetadata:\n  author: alice\n  author: bob\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "duplicate field 'author' in metadata" "duplicate metadata key"

new_case "metadata value with a control character"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: "Use when adding."\nmetadata:\n  author: a\001b\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "metadata key 'author' contains a control character" "metadata control character"

new_case "metadata nested map"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: "Use when adding."\nmetadata:\n  outer:\n    inner: x\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "must be a space-indented 'key: value' line" "nested metadata"

new_case "metadata value that is not a valid scalar"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: "Use when adding."\nmetadata:\n  author: "unclosed\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "metadata key 'author' has an opening double quote" "bad metadata value"

# ── Negative cases: fields and length ──────────────────────────────────────────
for field in when_to_use argument-hint disable-model-invocation; do
  new_case "non-portable field: ${field}"
  add_skill add-chart
  printf -- '---\nname: add-chart\ndescription: "Use when adding."\n%s: something\n---\n' "$field" | set_skill_file add-chart
  run_check "$TREE"
  expect_fail "unsupported field '${field}'" "field ${field}"
done

new_case "SKILL.md of 500 lines"
add_skill add-chart
write_skill_file "$(skill_file add-chart)" add-chart 500
assert_eq 500 "$(awk 'END {print NR}' "$(skill_file add-chart)")" "fixture has 500 lines"
run_check "$TREE"
expect_fail "too long" "500 lines"

# ── Negative cases: symlinks and orphans ───────────────────────────────────────
new_case ".claude/skills/<name> missing"
add_valid_tree
rm "${TREE}/.claude/skills/add-chart"
run_check "$TREE"
expect_fail "symlink missing" "missing link"

new_case ".claude/skills/<name> is a real directory copy"
add_valid_tree
rm "${TREE}/.claude/skills/add-chart"
mkdir "${TREE}/.claude/skills/add-chart"
cp "$(skill_file add-chart)" "${TREE}/.claude/skills/add-chart/SKILL.md"
run_check "$TREE"
expect_fail "symlink expected" "directory copy"

new_case ".claude/skills/<name> is a text file holding the link text"
add_valid_tree
rm "${TREE}/.claude/skills/add-chart"
printf '../../.agents/skills/add-chart' >"${TREE}/.claude/skills/add-chart"
run_check "$TREE"
expect_fail "symlink expected" "text file link"

new_case "symlink with an absolute target"
add_valid_tree
rm "${TREE}/.claude/skills/add-chart"
ln -s "${TREE}/.agents/skills/add-chart" "${TREE}/.claude/skills/add-chart"
run_check "$TREE"
expect_fail "symlink target is" "absolute target"

new_case "symlink to another skill's directory"
add_valid_tree
rm "${TREE}/.claude/skills/add-chart"
ln -s "../../.agents/skills/release-chart" "${TREE}/.claude/skills/add-chart"
run_check "$TREE"
expect_fail "symlink target is '../../.agents/skills/release-chart'" "wrong target"

new_case "link is correct but SKILL.md is not reachable through it"
add_valid_tree
rm "$(skill_file add-chart)"
run_check "$TREE"
expect_fail "symlink does not reach SKILL.md" "unreachable SKILL.md"
assert_contains "$OUT" "missing SKILL.md" "the missing file is reported too"

new_case "SKILL.md is itself a symlink"
add_valid_tree
mkdir "${TREE}/outside"
cp "$(skill_file add-chart)" "${TREE}/outside/real.md"
rm "$(skill_file add-chart)"
ln -s "../../../outside/real.md" "$(skill_file add-chart)"
run_check "$TREE"
expect_fail "symlink not allowed: SKILL.md must be a real file" "symlinked SKILL.md"

new_case ".agents/skills is itself a symlink"
add_valid_tree
mkdir "${TREE}/elsewhere"
mv "${TREE}/.agents/skills" "${TREE}/elsewhere/skills"
ln -s "../elsewhere/skills" "${TREE}/.agents/skills"
run_check "$TREE"
expect_fail "check-skills: .agents/skills: symlink not allowed" "symlinked skills root"

new_case ".agents is itself a symlink"
add_valid_tree
mkdir "${TREE}/elsewhere"
mv "${TREE}/.agents" "${TREE}/elsewhere/agents"
ln -s "elsewhere/agents" "${TREE}/.agents"
run_check "$TREE"
expect_fail "check-skills: .agents: symlink not allowed" "symlinked .agents"

new_case "canonical skill is itself a symlink"
add_valid_tree
mkdir "${TREE}/elsewhere"
mv "${TREE}/.agents/skills/add-chart" "${TREE}/elsewhere/add-chart"
ln -s "../../elsewhere/add-chart" "${TREE}/.agents/skills/add-chart"
run_check "$TREE"
expect_fail "symlink not allowed" "symlinked canonical skill"

new_case "orphan link in .claude/skills with no canonical skill"
add_valid_tree
ln -s "../../.agents/skills/ghost" "${TREE}/.claude/skills/ghost"
run_check "$TREE"
expect_fail "orphan" "orphan link"
assert_contains "$OUT" "check-skills: .claude/skills/ghost: orphan" "message names the link path"

new_case "orphan real directory in .claude/skills"
add_valid_tree
mkdir "${TREE}/.claude/skills/claude-only"
run_check "$TREE"
expect_fail "orphan" "orphan directory"

# ── Psych cross-check (needs ruby) ─────────────────────────────────────────────
# YAML 1.1 numbers with commas and underscores pass the bash rules; Psych reads them as
# integers or floats, and the cross-check must reject them in every string field.
for value in 1,000 1,000.5 0x_1,F; do
  for field in description license compatibility; do
    new_case "Psych: ${field} ${value}"
    need_ruby || continue
    add_skill add-chart
    if [[ "$field" == "description" ]]; then
      printf -- '---\nname: add-chart\ndescription: %s\n---\n' "$value" | set_skill_file add-chart
    else
      printf -- '---\nname: add-chart\ndescription: "Use when adding."\n%s: %s\n---\n' "$field" "$value" | set_skill_file add-chart
    fi
    run_check "$TREE"
    expect_fail "${field} is read by YAML as" "${field} '${value}'"
  done
  new_case "Psych: metadata value ${value}"
  need_ruby || continue
  add_skill add-chart
  printf -- '---\nname: add-chart\ndescription: "Use when adding."\nmetadata:\n  version: %s\n---\n' "$value" | set_skill_file add-chart
  run_check "$TREE"
  expect_fail "metadata key 'version' is read by YAML as" "metadata value '${value}'"
done

for key in true null 12; do
  new_case "Psych: metadata key ${key}"
  need_ruby || continue
  add_skill add-chart
  printf -- '---\nname: add-chart\ndescription: "Use when adding."\nmetadata:\n  %s: x\n---\n' "$key" | set_skill_file add-chart
  run_check "$TREE"
  expect_fail "metadata key" "metadata key ${key}"
  assert_contains "$OUT" "not a string" "metadata key ${key}: says it is not a string"
done

new_case "Psych: NUL byte in SKILL.md"
need_ruby || true
if [[ "$HAVE_RUBY" -eq 1 ]]; then
  add_skill add-chart
  printf -- '---\nname: add-chart\ndescription: ok\000x\n---\n' | set_skill_file add-chart
  run_check "$TREE"
  expect_fail "file contains a NUL byte" "NUL byte"
fi

new_case "Psych: blank description"
need_ruby || true
if [[ "$HAVE_RUBY" -eq 1 ]]; then
  add_skill add-chart
  printf -- '---\nname: add-chart\ndescription: " "\n---\n' | set_skill_file add-chart
  run_check "$TREE"
  expect_fail "description is blank" "whitespace-only description"
fi

new_case "Psych: a valid tree with metadata strings passes"
need_ruby || true
if [[ "$HAVE_RUBY" -eq 1 ]]; then
  add_skill add-chart
  printf -- '---\nname: add-chart\ndescription: "Use when adding."\nmetadata:\n  version: "1,000"\n  author: alice\n---\n' | set_skill_file add-chart
  run_check "$TREE"
  assert_eq 0 "$RC" "exit 0"
fi

# ── Ruby absent ────────────────────────────────────────────────────────────────
new_case "ruby absent: the cross-check is skipped with one warning"
add_valid_tree
run_check_no_ruby "" "$TREE"
assert_eq 0 "$RC" "exit 0"
assert_contains "$OUT" "check-skills: ruby not found, YAML cross-check skipped" "warning"
assert_eq 1 "$(printf '%s\n' "$OUT" | grep -c 'ruby not found')" "warning printed once"
assert_contains "$OUT" "3 skills OK" "still reports the skills"

new_case "ruby absent with CHECK_SKILLS_REQUIRE_YAML=1 is an error"
add_valid_tree
run_check_no_ruby 1 "$TREE"
expect_fail "ruby not found, YAML cross-check required" "required but missing"
assert_not_contains "$OUT" "skills OK" "no success line"

new_case "ruby absent still reports bash-rule violations"
add_valid_tree
printf -- '---\nname: add-chart\n---\n' | set_skill_file add-chart
run_check_no_ruby "" "$TREE"
expect_fail "description is missing" "bash rules still run"

# ── Hidden entries ─────────────────────────────────────────────────────────────
new_case "hidden directory under .agents/skills"
add_valid_tree
mkdir "${TREE}/.agents/skills/.hidden"
run_check "$TREE"
expect_fail "check-skills: .agents/skills/.hidden: hidden entry not allowed" "hidden canonical entry"

new_case "hidden entry under .claude/skills"
add_valid_tree
mkdir "${TREE}/.claude/skills/.hidden"
run_check "$TREE"
expect_fail "check-skills: .claude/skills/.hidden: hidden entry not allowed" "hidden link entry"

new_case "hidden file with two leading dots"
add_valid_tree
: >"${TREE}/.agents/skills/..odd"
run_check "$TREE"
expect_fail "hidden entry not allowed" "double-dot entry"

# ── Message coverage ───────────────────────────────────────────────────────────
new_case "plain description ending in a colon"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: Use when adding:\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "description is a plain scalar containing ': ', ' #' or a trailing ':'" "trailing colon"

new_case "plain description with a tab before a hash"
add_skill add-chart
printf -- '---\nname: add-chart\ndescription: Use when adding\t# note\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "description is a plain scalar containing a tab" "tab before hash"

new_case "name with a control character"
add_skill add-chart
printf -- '---\nname: add-chart\001\ndescription: "Use when adding."\n---\n' | set_skill_file add-chart
run_check "$TREE"
expect_fail "name contains a control character" "control character in name"

# ── Negative cases: reporting and usage ────────────────────────────────────────
new_case "two violations in one tree are both reported"
add_valid_tree
printf -- '---\nname: add-chart\ndescription: "Use when adding."\nwhen_to_use: x\n---\n' | set_skill_file add-chart
rm "${TREE}/.claude/skills/release-chart"
run_check "$TREE"
assert_eq 1 "$RC" "exit 1"
assert_contains "$OUT" "unsupported field 'when_to_use'" "first violation reported"
assert_contains "$OUT" "symlink missing" "second violation reported"
assert_not_contains "$OUT" "skills OK" "no success line"

new_case "ROOT is not a directory"
run_check "${SCRATCH}/does-not-exist"
assert_eq 2 "$RC" "exit 2"
assert_contains "$OUT" "not a directory" "message"

new_case "extra arguments"
run_check "$TREE" "$TREE"
assert_eq 2 "$RC" "exit 2"
assert_contains "$OUT" "usage:" "usage message"

# ── Result ─────────────────────────────────────────────────────────────────────
echo ""
if ((FAILURES > 0)); then
  echo "${FAILURES} assertion(s) failed"
  exit 1
fi
echo "All check-skills tests passed"
