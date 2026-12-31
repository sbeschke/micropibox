# Agent Instructions

This project uses **bd** (beads) for issue tracking. Run `bd prime` for full workflow context.

> **Architecture in one line:** Issues live in a local Dolt database
> (`.beads/dolt/`); cross-machine sync uses `bd dolt push/pull` (a
> git-compatible protocol), stored under `refs/dolt/data` on your git
> remote — separate from `refs/heads/*` where your code lives.
> `.beads/issues.jsonl` is a passive export, not the wire protocol.
>
> See [sync-concepts](https://github.com/gastownhall/beads/blob/main/docs/core-concepts/sync-concepts.md)
> for the one-screen overview and anti-patterns (don't treat JSONL as the
> source of truth; don't `bd import` during normal operation; don't
> reach for third-party Dolt hosting before trying the default).

## Quick Reference

```bash
bd ready              # Find available work
bd show <id>          # View issue details
bd update <id> --claim  # Claim work atomically
bd close <id>         # Complete work
```

## Non-Interactive Shell Commands

**ALWAYS use non-interactive flags** with file operations to avoid hanging on confirmation prompts.

Shell commands like `cp`, `mv`, and `rm` may be aliased to include `-i` (interactive) mode on some systems, causing the agent to hang indefinitely waiting for y/n input.

**Use these forms instead:**
```bash
# Force overwrite without prompting
cp -f source dest           # NOT: cp source dest
mv -f source dest           # NOT: mv source dest
rm -f file                  # NOT: rm file

# For recursive operations
rm -rf directory            # NOT: rm -r directory
cp -rf source dest          # NOT: cp -r source dest
```

**Other commands that may prompt:**
- `scp` - use `-o BatchMode=yes` for non-interactive
- `ssh` - use `-o BatchMode=yes` to fail instead of prompting
- `apt-get` - use `-y` flag
- `brew` - use `HOMEBREW_NO_AUTO_UPDATE=1` env var

## Git Policy

This is the project's git policy. It is project instruction, so it wins over the
generic "conservative" wording in the generated Beads blocks below.

- **Commit the outcome of every bead.** When you close a bead, commit the code
  and `.beads/issues.jsonl` changes that belong to it, locally, in the same
  session. One commit per bead, named after the bead, so `git log` maps to the
  tracker. If a bead produced no repository changes, there is nothing to commit.
- **Never push.** No `git push`, no `git pull`, no remote sync, and no
  `bd dolt push`/`bd dolt pull`. This checkout is local-only; there is no remote
  to push to, and adding one is not part of the workflow.
- Committing does not mean committing junk: keep keys out of the tree (see
  README "Secrets"), never commit a real API key, and let the quality gates run
  before the commit rather than after.

## Quality Gates

Run the same gate locally that CI runs on every branch push
(`.github/workflows/tests.yml`):

```bash
bash tests/providers.sh
```

It is the only test entry point, runs offline in a throwaway `MICROPIBOX_HOME`,
and needs `node` and `script(1)` (util-linux) for full coverage — it skips the
`inference.coop` model checks and the first-launch chooser checks without them,
while CI fails on any skip. Syntax checks are cheap and part of CI too:
`bash -n bin/micropibox install.sh tests/*.sh`, `sh -n guest/scripts/*.sh`, and
`node --check tools/*.mjs`.

<!-- BEGIN BEADS INTEGRATION v:1 profile:minimal hash:cdcea925 -->
## Beads Issue Tracker

This project uses **bd (beads)** for issue tracking. Run `bd prime` to see full workflow context and commands.

### Quick Reference

```bash
bd ready              # Find available work
bd show <id>          # View issue details
bd update <id> --claim  # Claim work
bd close <id>         # Complete work
```

### Rules

- Use `bd` for ALL task tracking — do NOT use TodoWrite, TaskCreate, or markdown TODO lists
- Run `bd prime` for detailed command reference and session close protocol
- Use `bd remember` for durable project facts — not per-tool memory files, which fragment across accounts; keep per-operator preferences in your harness's own memory

**Architecture in one line:** issues live in a local Dolt DB; sync uses `refs/dolt/data` on your git remote; `.beads/issues.jsonl` is a passive export. See https://github.com/gastownhall/beads/blob/main/docs/core-concepts/sync-concepts.md for details and anti-patterns.

## Agent Context Profiles

The managed Beads block is task-tracking guidance, not permission to override repository, user, or orchestrator instructions.

- **Conservative (default)**: Use `bd` for task tracking. Commit each closed bead locally, as described in the Git Policy above; never push or run Dolt remote sync. At handoff, report changed files, validation, and the commit you made.
- **Minimal**: Keep tool instruction files as pointers to `bd prime`; use the same commit-locally policy unless active instructions say otherwise.
- **Team-maintainer**: Only when the repository explicitly opts in, agents may close beads, run quality gates, commit, and push as part of session close. A current "do not commit" or "do not push" instruction still wins.

## Session Completion

This protocol applies when ending a Beads implementation workflow. It is subordinate to explicit user, repository, and orchestrator instructions.

1. **File issues for remaining work** - Create beads for anything that needs follow-up
2. **Run quality gates** (if code changed) - Tests, linters, builds
3. **Update issue status** - Close finished work, update in-progress items
4. **Commit the bead's outcome** (Git Policy above) - One local commit per bead,
   including the `.beads/issues.jsonl` export, after the quality gates:
   ```bash
   git status
   git add -A
   git commit -F - <<'MSG'
   <bead id>: <title>

   <what changed and why, plus how it was validated>
   MSG

   # Never in this project: git push, git pull, bd dolt push, bd dolt pull.
   ```
5. **Hand off** - Summarize changes, validation, issue status, and the commit made

**Critical rules:**
- Explicit user or orchestrator instructions override this Beads block.
- Commit every closed bead locally (Git Policy); do not push, and do not add a remote.
- If a required sync or push is blocked, stop and report the exact command and error.
<!-- END BEADS INTEGRATION -->

<!-- BEGIN BEADS CODEX SETUP: generated by bd setup codex -->
## Beads Issue Tracker

Use Beads (`bd`) for durable task tracking in repositories that include it. Use the `beads` skill at `.agents/skills/beads/SKILL.md` (project install) or `~/.agents/skills/beads/SKILL.md` (global install) for Beads workflow guidance, then use the `bd` CLI for issue operations.

### Quick Reference

```bash
bd ready                # Find available work
bd show <id>            # View issue details
bd update <id> --claim  # Claim work
bd close <id>           # Complete work
bd prime                # Refresh Beads context
```

### Rules

- Use `bd` for all task tracking; do not create markdown TODO lists.
- Run `bd prime` when Beads context is missing or stale. Codex 0.129.0+ can load Beads context automatically through native hooks; use `/hooks` to inspect or toggle them.
- Keep durable project facts in Beads via `bd remember` rather than in per-tool memory files, which fragment across accounts; per-operator preferences belong in your harness's own memory.

**Architecture in one line:** issues live in a local Dolt DB; sync uses `refs/dolt/data` on your git remote; `.beads/issues.jsonl` is a passive export. See https://github.com/gastownhall/beads/blob/main/docs/core-concepts/sync-concepts.md for details and anti-patterns.
<!-- END BEADS CODEX SETUP -->
