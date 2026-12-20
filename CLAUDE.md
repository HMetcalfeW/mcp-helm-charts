@AGENTS.md

## Claude Code

- `.claude/settings.local.json` is personal and ignored. Only `.claude/skills/` is ever tracked.
- Give each parallel subagent its own git worktree.
- Skills load from `.claude/skills/`, which holds links to `.agents/skills/`; edit the canonical files there.
