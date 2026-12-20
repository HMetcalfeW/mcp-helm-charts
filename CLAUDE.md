@AGENTS.md

## Claude Code

- `.claude/settings.local.json` is personal and ignored. `.claude/settings.json` and `.claude/skills/` are the only trackable entries under `.claude/`.
- Give each parallel subagent its own git worktree.
- Skills load from `.claude/skills/`, which holds links to `.agents/skills/`; edit the canonical files there.
