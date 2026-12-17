# CLAUDE.md

@AGENTS.md

## Claude Code only
- **Start with `/kickoff`** (`.claude/skills/kickoff/SKILL.md`): check the engine build, read the docs, check the machine, and write your reading, plan and doubts in plan mode before changing anything. The order of work across repos: forge `docs/guides/working-with-claude.md`.
- **Session rules are forge's,** copied into `.claude/rules/` from forge's `tools/claude/rules/` by `sync-check.sh`: worktrees, branches and pull requests; commands in the sandbox; plan and docs passes; coordinating sessions. Track work with the `track-work` skill and forge's `tools/github/track.py`.
- **In the sandbox, run `swift` and `xcodebuild` as plain commands:** no `cd` before them and no redirect after them, so they run outside Claude's sandbox. Point them at paths (`--package-path`, `-project`), cut output with their own options, and run them from your own worktree.
- **Hooks:** `guard-bash` and the settings' deny rules refuse a mistake with its fix; `check-before-stop` runs `scripts/check.sh` before a session finishes. Follow a denial's reason; never reword a command to get past it.
- **Skills:** `kickoff` (this repo's), `track-work`, `start-child` and `child-handback` (forge's).
