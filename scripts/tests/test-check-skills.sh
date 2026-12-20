#!/usr/bin/env bash
#
# test-check-skills.sh — Regression tests for scripts/check-skills.sh and
# scripts/check-skills-yaml.rb.
#
# Fixture trees are built at run time under a mktemp directory and never committed: Claude
# Code and Codex discover skills under .claude/skills and .agents/skills, so a checked-in
# broken tree could load as a real skill. The SKILL.md content cases share one tree, with
# one skill per case, so the checker (and ruby) runs once for all of them. Ruby is required,
# as it is for the checker itself.
#
# Usage:
#   ./scripts/tests/test-check-skills.sh
#   /bin/bash scripts/tests/test-check-skills.sh      # bash 3.2 on macOS
#
# Optional, to run the tests against another copy of the checker:
#   CHECKER=/path/check-skills.sh
#

set -euo pipefail
export LC_ALL=C

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECKER="${CHECKER:-${TESTS_DIR}/../check-skills.sh}"
VALIDATOR="${TESTS_DIR}/../check-skills-yaml.rb"

if ! command -v ruby >/dev/null 2>&1; then
  echo "test-check-skills: ruby is required (ships with macOS; apt install ruby on Debian and Ubuntu)" >&2
  exit 1
fi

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

repeat_char() { printf '%*s' "$2" '' | tr ' ' "$1"; }

skill_file() { echo "${TREE}/.agents/skills/$1/SKILL.md"; }

VALID_SKILL='---\nname: @ID@\ndescription: "Use when testing the checker."\nlicense: Apache-2.0\ncompatibility: "Any tool that reads Agent Skills."\n---\n\n# @ID@\n'

# make_skill ID [PRINTF_FORMAT]: a skill directory with its link; "@ID@" in the format is the id
make_skill() {
  local id="$1" fmt="${2:-$VALID_SKILL}"
  mkdir -p "${TREE}/.agents/skills/${id}"
  fmt="${fmt//@ID@/${id}}"
  # shellcheck disable=SC2059 # the format is the fixture content
  printf -- "$fmt" >"$(skill_file "$id")"
  ln -s "../../.agents/skills/${id}" "${TREE}/.claude/skills/${id}"
}

# pad_lines FILE N: appends filler lines until FILE has N lines
pad_lines() {
  local file="$1" have
  have="$(awk 'END {print NR}' "$file")"
  while [[ "$have" -lt "$2" ]]; do
    echo "filler line ${have}" >>"$file"
    have=$((have + 1))
  done
}

add_valid_tree() {
  make_skill verify-upstream
  make_skill add-chart
  make_skill release-chart
}

run_check() { OUT="$("$BASH" "$CHECKER" "$@" 2>&1)" && RC=0 || RC=$?; }

expect_fail() {
  assert_eq 1 "$RC" "$2: exit 1"
  assert_contains "$OUT" "$1" "$2: message"
}

# ── SKILL.md content: one tree, one skill per case, one run ────────────────────
new_case "SKILL.md content, one skill per case (single checker run)"
OK_IDS=()
BAD_IDS=()
BAD_NEEDLES=()
BAD_FILES=()
fm_ok() { make_skill "$1" "$2"; OK_IDS+=("$1"); }
fm_bad() { make_skill "$1" "$3"; BAD_IDS+=("$1"); BAD_NEEDLES+=("$2"); BAD_FILES+=(SKILL.md); }
# fm_bad_ref ID NEEDLE FORMAT [FILE [SHOWN]]: a valid skill whose references file (default x.md,
# reported as SHOWN) has the bad content
fm_bad_ref() {
  local file="${4:-x.md}"
  make_skill "$1"
  mkdir "${TREE}/.agents/skills/$1/references"
  # shellcheck disable=SC2059 # the format is the fixture content
  printf -- "$3" >"${TREE}/.agents/skills/$1/references/${file}"
  BAD_IDS+=("$1"); BAD_NEEDLES+=("$2"); BAD_FILES+=("references/${5:-$file}")
}

UNSAFE='contains a line separator, control or invisible character'
T='---\nname: @ID@\n'  # frontmatter start with a valid name
D='description: "x"\n' # a valid description
E='---\n'              # frontmatter end

# accepted
fm_ok ok-default "$VALID_SKILL"
fm_ok ok-all-fields "${T}description: \"Use when testing.\"\nlicense: Apache-2.0\ncompatibility: \"Any tool.\"\nallowed-tools: Read Grep\nmetadata:\n  author: alice\n  version: \"1,000\"\n${E}"
fm_ok ok-colon-and-hash "${T}description: \"Use when adding: a chart # not a comment\"\n${E}"
fm_ok ok-plain-description "${T}description: Use when adding a chart, after verifying upstream\n${E}"
fm_ok ok-plain-lookalikes "${T}description: 100%% sure it's v1.2.3\n${E}"
fm_ok ok-quoted-true "${T}description: \"true\"\n${E}"
fm_ok ok-escapes "${T}description: \"caf\\\\u00e9 \\\\\"quoted\\\\\" \\\\\\\\ done\"\n${E}"
fm_ok ok-quoted-name "---\nname: \"@ID@\"\n${D}${E}"
fm_ok ok-name-trailing-space "---\nname: @ID@   \n${D}${E}"
fm_ok ok-body-rule "${T}${D}${E}\nText.\n\n---\n\nname: not-frontmatter\n"
fm_ok ok-499-lines "${T}${D}${E}"
pad_lines "$(skill_file ok-499-lines)" 499
fm_ok ok-1024-description "${T}description: \"$(repeat_char a 1024)\"\n${E}"
fm_ok ok-quoted-y-n "${T}description: \"y\"\nmetadata:\n  \"n\": \"N\"\n${E}"
fm_ok ok-reference-without-frontmatter "$VALID_SKILL"
mkdir "${TREE}/.agents/skills/ok-reference-without-frontmatter/references"
printf 'Just notes.\n\tIndented with a tab.\n' >"${TREE}/.agents/skills/ok-reference-without-frontmatter/references/notes.md"
fm_ok ok-tab-comment "${T}${D}# a\tb\n${E}"
fm_ok ok-500-compatibility "${T}${D}compatibility: \"$(repeat_char a 500)\"\n${E}"

# file shape
fm_bad bad-utf8 "file is not valid UTF-8" "${T}description: caf\351\n${E}"
fm_bad bad-nul "file contains a NUL byte" "${T}description: ok\000x\n${E}"
fm_bad bad-no-frontmatter "frontmatter missing or not closed" '# only a body\n'
fm_bad bad-unclosed "frontmatter missing or not closed" "${T}${D}"
fm_bad bad-500-lines "too long: 500 lines" "${T}${D}${E}"
pad_lines "$(skill_file bad-500-lines)" 500

# raw text: comments are protected too
fm_bad bad-crlf "carriage return (CR)" '---\r\nname: @ID@\r\ndescription: "x"\r\n---\r\n'
fm_bad bad-cr-comment "carriage return (CR)" "${T}${D}# note\rallowed-tools: Bash\n${E}"
fm_bad bad-u2028-comment "${UNSAFE} (U+2028)" "${T}${D}# c\342\200\250name: evil\n${E}"
fm_bad bad-u2029-comment "${UNSAFE} (U+2029)" "${T}${D}# c\342\200\251name: evil\n${E}"
fm_bad bad-nel-comment "${UNSAFE} (U+0085)" "${T}${D}# c\302\205name: evil\n${E}"
fm_bad bad-vt-comment "line 4 contains a line separator, control or invisible character (U+000B)" "${T}${D}#\013name: evil\n${E}"
fm_bad bad-raw-bidi "${UNSAFE} (U+202E)" "${T}description: \"a\342\200\256b\"\n${E}"
fm_bad bad-raw-zero-width "${UNSAFE} (U+200B)" "${T}${D}# a\342\200\213b\n${E}"
fm_bad bad-raw-private-use "${UNSAFE} (U+E000)" "${T}${D}# a\356\200\200b\n${E}"
fm_bad bad-raw-variation-selector "${UNSAFE} (U+FE0F)" "${T}description: \"a\357\270\217\"\n${E}"
fm_bad bad-raw-variation-supplement "${UNSAFE} (U+E0100)" "${T}description: \"a\363\240\204\200\"\n${E}"
fm_bad bad-raw-hangul-filler "${UNSAFE} (U+3164)" "${T}description: \"\343\205\244\"\n${E}"
fm_bad bad-raw-cgj "${UNSAFE} (U+034F)" "${T}description: \"a\315\217\"\n${E}"
fm_bad bad-raw-bom "${UNSAFE} (U+FEFF)" '\357\273\277---\nname: @ID@\ndescription: "x"\n---\n'
fm_bad bad-delimiter-cr "line 1 contains a carriage return (CR)" '---\r\nname: @ID@\ndescription: "x"\n---\n'
fm_bad bad-body-tag-char "line 6 ${UNSAFE} (U+E0041)" "${T}${D}${E}\nBody \363\240\201\201 text\n"
fm_bad bad-body-esc "line 6 ${UNSAFE} (U+001B)" "${T}${D}${E}\nBody \033[2J\n"
fm_bad bad-body-cr "line 6 contains a carriage return (CR)" "${T}${D}${E}\nBody\r\n"
fm_bad_ref bad-ref-bidi "line 1 ${UNSAFE} (U+202E)" 'a\342\200\256b\n'
fm_bad_ref bad-ref-nonascii-name "line 1 contains a carriage return (CR)" 'a\r\n' "$(printf 'caf\303\251.md')" 'caf\xC3\xA9.md'
fm_bad_ref bad-ref-utf8 "file is not valid UTF-8" 'caf\351\n'

# decoded values: escapes the raw-text rules cannot see
fm_bad bad-ansi-escape "description ${UNSAFE} (U+001B)" "${T}description: \"\\\\x1b[2J\"\n${E}"
fm_bad bad-bidi-escape "description ${UNSAFE} (U+202E)" "${T}description: \"a\\\\u202eb\"\n${E}"
fm_bad bad-nul-escape "description ${UNSAFE} (U+0000)" "${T}description: \"\\\\0\"\n${E}"
fm_bad bad-escaped-variation-selector "description ${UNSAFE} (U+FE0F)" "${T}description: \"a\\\\uFE0F\"\n${E}"
fm_bad bad-escaped-tag-supplement "description ${UNSAFE} (U+E0100)" "${T}description: \"a\\\\U000E0100\"\n${E}"
fm_bad bad-escaped-cgj "description ${UNSAFE} (U+034F)" "${T}description: \"a\\\\u034F\"\n${E}"
fm_bad bad-escaped-word-joiner "description ${UNSAFE} (U+2060)" "${T}description: \"a\\\\u2060\"\n${E}"
fm_bad bad-escaped-hangul-filler "description ${UNSAFE} (U+3164)" "${T}description: \"a\\\\u3164\"\n${E}"
fm_bad bad-braille-blank "description is blank" "${T}description: \"\\\\u2800\"\n${E}"
fm_bad bad-zero-width-only "description is blank" "${T}description: \"\\\\u200b\"\n${E}"
fm_bad bad-tab-license "license ${UNSAFE} (U+0009)" "${T}${D}license: \"\\\\t\"\n${E}"
fm_bad bad-bell-metadata "metadata value for \"k\" ${UNSAFE} (U+0007)" "${T}${D}metadata:\n  k: \"\\\\x07\"\n${E}"
fm_bad bad-metadata-key-bidi "metadata key \"a\\u202Eb\" ${UNSAFE} (U+202E)" "${T}${D}metadata:\n  \"a\\\\u202eb\": ok\n${E}"
fm_bad bad-metadata-key-long "characters, the limit is 64" "${T}${D}metadata:\n  $(repeat_char k 65): ok\n${E}"
fm_bad bad-invisible-name "name is blank" "---\nname: \"\\\\u200b\"\n${D}${E}"

# YAML shape
fm_bad bad-syntax "frontmatter is not valid YAML" "${T}description: [\n${E}"
fm_bad bad-empty-map "frontmatter is read by YAML as null, not a map" '---\n---\n'
fm_bad bad-scalar-doc "frontmatter is read by YAML as a scalar, not a map" '---\njust text\n---\n'
fm_bad bad-list-doc "frontmatter is read by YAML as a list, not a map" '---\n- a\n- b\n---\n'
fm_bad bad-dup-top "duplicate key \"name\" at the top level" "${T}name: @ID@\n${D}${E}"
fm_bad bad-dup-metadata "duplicate key \"k\" in metadata" "${T}${D}metadata:\n  k: a\n  k: b\n${E}"
fm_bad bad-merge-key "YAML merge keys (<<) are not allowed" "${T}<<: {description: hidden}\n${E}"
fm_bad bad-merge-nested "YAML merge keys (<<) are not allowed" "${T}${D}metadata:\n  <<: {a: b}\n${E}"
fm_bad bad-anchor "YAML anchors are not allowed" "${T}description: &d \"x\"\n${E}"
fm_bad bad-alias "YAML aliases are not allowed" "${T}${D}metadata:\n  a: &v one\n  b: *v\n${E}"
fm_bad bad-tag "YAML tags are not allowed" "${T}description: !!str 12\n${E}"
fm_bad bad-complex-key "key that is not a plain scalar" "${T}${D}? [a, b]\n: c\n${E}"
fm_bad bad-int-key "field 1000 is read by YAML as an integer" "${T}${D}1,000: z\n${E}"
fm_bad bad-flow-map "frontmatter has 1 top-level line but YAML reads 2 keys" '---\n{name: @ID@, description: x}\n---\n'
fm_bad bad-unsupported-field "unsupported field \"when_to_use\"" "${T}${D}when_to_use: now\n${E}"

# name and description
fm_bad bad-name-missing "name is missing" "---\n${D}${E}"
fm_bad bad-name-invalid "name \"Add-Chart\" is invalid" "---\nname: Add-Chart\n${D}${E}"
fm_bad bad-name-mismatch "name \"other\" must equal the directory name \"bad-name-mismatch\"" "---\nname: other\n${D}${E}"
fm_bad bad-name-long "name is 65 characters, the limit is 64" "---\nname: $(repeat_char a 65)\n${D}${E}"
fm_bad bad-name-number "plain scalar \"12\" is read as null" "---\nname: 12\n${D}${E}"
fm_bad bad-description-missing "description is missing" "${T}${E}"
fm_bad bad-description-empty "description is blank" "${T}description: \"\"\n${E}"
fm_bad bad-description-blank "description is blank" "${T}description: \" \"\n${E}"
fm_bad bad-description-long "description is 1025 characters, the limit is 1024" "${T}description: \"$(repeat_char a 1025)\"\n${E}"

# other fields
fm_bad bad-compat-long "compatibility is 501 characters, the limit is 500" "${T}${D}compatibility: \"$(repeat_char a 501)\"\n${E}"
fm_bad bad-license-int "license is read by YAML as an integer" "${T}${D}license: 1,000\n${E}"
fm_bad bad-license-map "license is read by YAML as a map, not a string" "${T}${D}license:\n  a: b\n${E}"
fm_bad bad-multiline-quoted "frontmatter has 3 top-level lines but YAML reads 2 keys" "${T}description: \"a\nb\"\n${E}"
fm_bad bad-tools-list "allowed-tools is read by YAML as a list" "${T}${D}allowed-tools: [Read]\n${E}"
fm_bad bad-metadata-string "metadata is read by YAML as a string, not a map of strings" "${T}${D}metadata: text\n${E}"
fm_bad bad-metadata-list "metadata is read by YAML as a list, not a map of strings" "${T}${D}metadata:\n  - a\n${E}"
fm_bad bad-metadata-int-value "metadata value for \"v\" is read by YAML as an integer" "${T}${D}metadata:\n  v: 1,000\n${E}"
fm_bad bad-metadata-int-key "metadata key 1000 is read by YAML as an integer" "${T}${D}metadata:\n  1,000: x\n${E}"

# values YAML does not read as strings
fm_bad bad-time "YAML reads a value as Time, not a string" "${T}description: 2001-12-14 21:59:43.10 -5\n${E}"
fm_bad bad-date "YAML reads a value as Date, not a string" "${T}description: 2001-12-14\n${E}"
fm_bad bad-symbol "YAML reads a value as Symbol, not a string" "${T}description: :sym\n${E}"
fm_bad bad-comma-int "description is read by YAML as an integer" "${T}description: 1,000\n${E}"
fm_bad bad-hex-comma "description is read by YAML as an integer" "${T}description: 0x_1,F\n${E}"
fm_bad bad-float "description is read by YAML as a float" "${T}description: 1,000.5\n${E}"
fm_bad bad-bool-yes "description is read by YAML as a boolean" "${T}description: yes\n${E}"
fm_bad bad-plain-true "plain scalar \"true\" is read as null" "${T}description: true\n${E}"
fm_bad bad-plain-null "plain scalar \"~\" is read as null" "${T}description: ~\n${E}"
fm_bad bad-plain-1e3 "plain scalar \"1e3\" is read as null" "${T}description: 1e3\n${E}"
fm_bad bad-plain-0o17 "plain scalar \"0o17\" is read as null" "${T}description: 0o17\n${E}"
fm_bad bad-plain-y "plain scalar \"y\" is read as null" "${T}description: y\n${E}"
fm_bad bad-plain-N-metadata "plain scalar \"N\" is read as null" "${T}${D}metadata:\n  k: N\n${E}"
fm_bad bad-plain-inf "plain scalar \".inf\" is read as null" "${T}description: .inf\n${E}"

run_check "$TREE"
assert_eq 1 "$RC" "the tree fails"
for id in "${OK_IDS[@]}"; do
  if [[ "$OUT" == *".agents/skills/${id}/"* ]]; then bad "${id}: reported but valid"; else pass "${id}: accepted"; fi
done
for i in "${!BAD_IDS[@]}"; do
  id="${BAD_IDS[$i]}"
  needle="${BAD_NEEDLES[$i]}"
  lines="$(printf '%s\n' "$OUT" | grep -F ".agents/skills/${id}/${BAD_FILES[$i]}: " || true)"
  if [[ "$lines" == *"$needle"* ]]; then
    pass "${id}: ${needle}"
  else
    bad "${id}: missing '${needle}'"
  fi
done

# ── Directory structure and symlinks ───────────────────────────────────────────
new_case "valid tree with three skills"
add_valid_tree
run_check "$TREE"
assert_eq 0 "$RC" "exit 0"
assert_contains "$OUT" "check-skills: 3 skills OK" "reports the skill count"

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
expect_fail "check-skills: .agents/skills/add-chart: missing SKILL.md" "no SKILL.md"
assert_contains "$OUT" "symlink does not reach SKILL.md" "the link no longer reaches SKILL.md"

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

new_case "link with an absolute target"
add_valid_tree
rm "${TREE}/.claude/skills/add-chart"
ln -s "${TREE}/.agents/skills/add-chart" "${TREE}/.claude/skills/add-chart"
run_check "$TREE"
expect_fail "symlink target is" "absolute target"

new_case "link to another skill's directory"
add_valid_tree
rm "${TREE}/.claude/skills/add-chart"
ln -s "../../.agents/skills/release-chart" "${TREE}/.claude/skills/add-chart"
run_check "$TREE"
expect_fail "symlink target is '../../.agents/skills/release-chart'" "wrong target"

new_case "orphan link and orphan directory in .claude/skills"
add_valid_tree
ln -s "../../.agents/skills/ghost" "${TREE}/.claude/skills/ghost"
mkdir "${TREE}/.claude/skills/claude-only"
run_check "$TREE"
expect_fail "check-skills: .claude/skills/ghost: orphan" "orphan link"
assert_contains "$OUT" "check-skills: .claude/skills/claude-only: orphan" "orphan directory"

new_case "hidden entries"
add_valid_tree
mkdir "${TREE}/.agents/skills/.hidden" "${TREE}/.claude/skills/.hidden"
: >"${TREE}/.agents/skills/..odd"
run_check "$TREE"
expect_fail "check-skills: .agents/skills/.hidden: hidden entry not allowed" "hidden canonical entry"
assert_contains "$OUT" "check-skills: .claude/skills/.hidden: hidden entry not allowed" "hidden link entry"
assert_contains "$OUT" "check-skills: .agents/skills/..odd: hidden entry not allowed" "double-dot entry"

new_case "SKILL.md is a symlink"
add_valid_tree
mkdir "${TREE}/outside"
mv "$(skill_file add-chart)" "${TREE}/outside/real.md"
ln -s "../../../outside/real.md" "$(skill_file add-chart)"
run_check "$TREE"
expect_fail "check-skills: .agents/skills/add-chart/SKILL.md: symlink not allowed" "symlinked SKILL.md"

new_case "a symlink inside a skill directory"
add_valid_tree
mkdir "${TREE}/.agents/skills/add-chart/references"
ln -s /etc/hosts "${TREE}/.agents/skills/add-chart/references/hosts.md"
run_check "$TREE"
expect_fail "check-skills: .agents/skills/add-chart/references/hosts.md: symlink not allowed" "nested symlink"

new_case "a canonical skill that is a symlink"
add_valid_tree
mkdir "${TREE}/elsewhere"
mv "${TREE}/.agents/skills/add-chart" "${TREE}/elsewhere/add-chart"
ln -s "../../elsewhere/add-chart" "${TREE}/.agents/skills/add-chart"
run_check "$TREE"
expect_fail "check-skills: .agents/skills/add-chart: symlink not allowed" "symlinked canonical skill"

for root in .agents .agents/skills .claude .claude/skills; do
  new_case "${root} is itself a symlink"
  add_valid_tree
  mkdir "${TREE}/elsewhere"
  mv "${TREE}/${root}" "${TREE}/elsewhere/moved"
  ln -s "${TREE}/elsewhere/moved" "${TREE}/${root}"
  run_check "$TREE"
  expect_fail "check-skills: ${root}: symlink not allowed" "symlinked ${root}"
done

# ── Reporting, usage and ruby ──────────────────────────────────────────────────
new_case "two violations in one tree are both reported"
add_valid_tree
printf -- '---\nname: add-chart\ndescription: "x"\nwhen_to_use: x\n---\n' >"$(skill_file add-chart)"
rm "${TREE}/.claude/skills/release-chart"
run_check "$TREE"
assert_eq 1 "$RC" "exit 1"
assert_contains "$OUT" "unsupported field \"when_to_use\"" "first violation reported"
assert_contains "$OUT" "symlink missing" "second violation reported"
assert_not_contains "$OUT" "skills OK" "no success line"

new_case "ROOT is not a directory, and extra arguments"
run_check "${SCRATCH}/does-not-exist"
assert_eq 2 "$RC" "not a directory: exit 2"
assert_contains "$OUT" "not a directory" "message"
run_check "$TREE" "$TREE"
assert_eq 2 "$RC" "extra arguments: exit 2"
assert_contains "$OUT" "usage:" "usage message"

new_case "ruby missing is an error"
add_valid_tree
NO_RUBY_BIN="${SCRATCH}/no-ruby-bin"
mkdir -p "$NO_RUBY_BIN"
ln -s "$(command -v dirname)" "${NO_RUBY_BIN}/dirname"
OUT="$(env "PATH=${NO_RUBY_BIN}" "$BASH" "$CHECKER" "$TREE" 2>&1)" && RC=0 || RC=$?
expect_fail "check-skills: ruby not found" "no ruby"
assert_contains "$OUT" "apt install ruby" "says how to install it"
assert_not_contains "$OUT" "skills OK" "no success line"

new_case "a skill whose only file is a lowercase skill.md"
mkdir "${TREE}/.agents/skills/lower-case"
printf -- '---\nname: lower-case\ndescription: "x"\n---\n' >"${TREE}/.agents/skills/lower-case/skill.md"
ln -s "../../.agents/skills/lower-case" "${TREE}/.claude/skills/lower-case"
run_check "$TREE"
expect_fail "check-skills: .agents/skills/lower-case: missing SKILL.md" "lowercase skill.md"
assert_contains "$OUT" "symlink does not reach SKILL.md" "the link does not reach SKILL.md either"

new_case "a validator that fails without printing anything"
add_valid_tree
STUB_BIN="${SCRATCH}/stub-bin"
mkdir -p "$STUB_BIN"
printf '#!/bin/sh\nexit 1\n' >"${STUB_BIN}/ruby"
chmod +x "${STUB_BIN}/ruby"
for tool in dirname find readlink grep; do ln -s "$(command -v "$tool")" "${STUB_BIN}/${tool}"; done
OUT="$(env "PATH=${STUB_BIN}" "$BASH" "$CHECKER" "$TREE" 2>&1)" && RC=0 || RC=$?
expect_fail "the validator exited with status 1" "silent ruby failure"
assert_not_contains "$OUT" "skills OK" "no success line"

new_case "the validator: usage and an unreadable SKILL.md"
OUT="$(ruby "$VALIDATOR" 2>&1)" && RC=0 || RC=$?
assert_eq 2 "$RC" "no arguments: exit 2"
assert_contains "$OUT" "usage: check-skills-yaml.rb" "usage message"
OUT="$(ruby "$VALIDATOR" "$TREE" no-such-skill 2>&1)" && RC=0 || RC=$?
expect_fail "check-skills: .agents/skills/no-such-skill: missing SKILL.md" "no such skill directory"

# ── Result ─────────────────────────────────────────────────────────────────────
echo ""
if ((FAILURES > 0)); then
  echo "${FAILURES} assertion(s) failed"
  exit 1
fi
echo "All check-skills tests passed"
