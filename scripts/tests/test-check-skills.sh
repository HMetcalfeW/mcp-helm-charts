#!/usr/bin/env bash
# Tests for scripts/check-skills.sh. CHECKER=/path runs them against another copy.
# shellcheck disable=SC2016 # each row's change is eval'd inside its fixture
set -euo pipefail
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE # a git hook must not point the fixtures at this repo

checker="${CHECKER:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/check-skills.sh}"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/check-skills.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
failures=0
skill=.agents/skills/demo
md="${skill}/SKILL.md"
link=.claude/skills/demo

fixture() {
  rm -rf "$tmp/repo"
  mkdir -p "$tmp/repo/${skill}" "$tmp/repo/.claude/skills"
  cd "$tmp/repo"
  front demo 'Use in tests.'
  ln -s "../../${skill}" "$link"
  printf 'rules\n' >AGENTS.md
  printf '@AGENTS.md\n' >CLAUDE.md
  git init -q
}

# front NAME DESCRIPTION: a SKILL.md; the body holds a tab and non-ASCII text, which are allowed
front() { printf -- '---\nname: %s\ndescription: %s\n---\n\n\tcaf\303\251\n' "$1" "$2" >"$md"; }

long() { printf '%*s' "$1" '' | tr ' ' a; }

# row STATUS CHANGE WANT...: apply CHANGE to a good tree; expect STATUS and every WANT in the output
row() {
  local status="$1" change="$2" out got=0 want
  shift 2
  fixture
  eval "$change"
  out="$(PATH="${run_path:-$PATH}" "$BASH" "$checker" "$tmp/repo" 2>&1)" || got=$?
  for want in "$@"; do
    if [[ $got != "$status" || $out != *"$want"* ]]; then
      echo "FAIL ${change}: want ${status} '${want}', got ${got}: ${out}"
      failures=$((failures + 1))
    fi
  done
}

row 0 ':' '1 skills OK'
row 0 'front demo "$(long 1024)"' '1 skills OK'
row 0 'front demo "$(printf "x\nlicense: x\ncompatibility: x\nmetadata: {}")"' '1 skills OK'
row 1 'rm "$md"' "${skill}: SKILL.md is missing"
row 1 'mv "$md" "${skill}/skill.md"' "${skill}: SKILL.md is missing"
row 1 'rm "$link"' "${link}: must be a symlink"
row 1 'rm "$link"; cp -R "$skill" "$link"' "${link}: must be a symlink"
row 1 'rm "$link"; ln -s "$PWD/$skill" "$link"' "${link}: must be a symlink"
row 1 'mkdir -p "$tmp/other/$skill"; mv .claude "$tmp/other"; ln -s "$tmp/other/.claude" .claude' "${link}: must be a symlink"
row 1 'ln -s ../../.agents/skills/ghost .claude/skills/ghost' '.claude/skills/ghost: has no skill'
row 1 'rm -r .agents .claude' '.agents/skills: no skills found'
row 1 'printf "# no frontmatter\n" >"$md"' "${md}: frontmatter is missing"
row 1 'front demo "["' "${md}: frontmatter is not valid YAML"
row 1 'printf -- "---\n- a\n---\n" >"$md"' "${md}: frontmatter is not a map"
row 1 'front other x' "${md}: name must be \"demo\""
row 1 'front demo "\" \""' "${md}: description must be"
row 1 'front demo "$(printf "x\nhooks: {}\nallowed-tools: Bash")"' 'field "hooks"' 'field "allowed-tools"'
row 1 'front demo "$(long 1025)"' "${md}: description must be"
row 1 'printf "ok\ncaf\351\n" >>AGENTS.md' 'AGENTS.md: line 3: invalid UTF-8'
row 1 'printf "a\342\200\256b\n" >>CLAUDE.md' 'CLAUDE.md: line 2: hidden character U+202E'
row 1 'printf "a\342\200\213b\n" >"${skill}/notes.md"' "${skill}/notes.md: line 1: hidden character U+200B"
row 1 'printf "\363\240\201\201\n" >.agents/extra.md' '.agents/extra.md: line 1: hidden character U+E0041'
row 1 'printf "\033[2J\n" >>"$md"' "${md}: line 7: hidden character U+001B"
row 1 'printf "a\r\n" >>AGENTS.md' 'AGENTS.md: line 2: hidden character U+000D'
row 1 'ln -s ../../../AGENTS.md "${skill}/linked.md"' "${skill}/linked.md: not a regular file"
row 1 'rm "$link"; front other x' "${md}: name must be" "${link}: must be a symlink"
row 1 'printf "a\342\200\250b\n" >>AGENTS.md; git add AGENTS.md' 'AGENTS.md: line 2: hidden character U+2028'
row 1 'rm -rf .git' 'git ls-files failed'
mkdir "$tmp/empty"
run_path="$tmp/empty"
row 1 ':' 'ruby not found'

if ((failures)); then
  echo "test-check-skills: ${failures} failed"
  exit 1
fi
echo "test-check-skills: all passed"
