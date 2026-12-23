# Claude Code hooks for sail-worktree

`sail-worktree-guard.sh` makes the harness worktree lifecycle **deterministic** instead of
relying on the agent remembering the SKILL.md instructions — the two failure modes it closes
(observed with lighter models):

- **Forgotten cleanup**: the agent removes the worktree with `ExitWorktree` while its container and
  databases are still up. The `PreToolUse` hook **blocks** that whenever `compose.sail-worktree.yaml`
  is present, and names the right steps: `ExitWorktree` with action `keep` (which always passes), then
  `sails cleanup <branch>` in the main checkout.
- **Half-finished setup**: the agent enters a worktree and stops before wiring the Sail infra. The
  `PostToolUse` hook on `EnterWorktree` tells it to run `sails adopt`, and how to finish.

It can't cover everything: Claude Code removes a clean, unnamed worktree itself when its session ends,
and runs no hook for it. `sails create`, `adopt` and `cleanup` list what such removals leave behind.

## Install (once, for every project)

```
sails install-hooks --user
```

Writes `~/.claude/settings.json`, so every project is covered. Safe globally: it blocks only
inside a wired worktree, reminds only in a Sail project, and is a no-op everywhere else.

### Per project

```
sails install-hooks [dir] [--force]
```

Writes the project's `.claude/settings.json` — skipped with a note when the user-level install
already covers it, unless `--force` is passed.

Both forms are idempotent: they create the settings file if absent and merge both hook entries
into an existing one (jq required for the merge), leaving every other key — and
`settings.local.json` — alone. `sails adopt` and the worktree's `create`/`adopt` warn when
neither file has the hook.

### Manual fallback

Only needed when the target `settings.json` already exists and jq is not installed (without the
file, the command writes it either way). Merge this in yourself, adjusting the path to this repo:

```json
{
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "ExitWorktree",
        "hooks": [
          { "type": "command", "command": "bash /path/to/sail-stacks/hooks/sail-worktree-guard.sh" }
        ]
      }
    ],
    "PostToolUse": [
      {
        "matcher": "EnterWorktree",
        "hooks": [
          { "type": "command", "command": "bash /path/to/sail-stacks/hooks/sail-worktree-guard.sh" }
        ]
      }
    ]
  }
}
```

## Notes

- The guard is intentionally dumb: `compose.sail-worktree.yaml` present ⇒ infra wired ⇒ block.
  It never talks to Docker, so it adds no latency and can't hang.
- The `EnterWorktree` reminder fires only where `artisan` and a base compose file mentioning
  Sail exist, so a user-level install stays silent in every other repo.
- Escape hatch: `SWT_GUARD_DISABLE=1` in the environment skips all checks.
- Leftovers that already exist: `sails prune` lists them.
