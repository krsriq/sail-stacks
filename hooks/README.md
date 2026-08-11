# Claude Code hooks for sail-worktree

`sail-worktree-guard.sh` makes the harness worktree lifecycle **deterministic** instead of
relying on the agent remembering the SKILL.md instructions — the two failure modes it closes
(observed with lighter models):

- **Forgotten teardown**: the agent calls `ExitWorktree` while the worktree's Sail container +
  database are still up, leaving orphans to chase. The `PreToolUse` hook **blocks** the call
  whenever `compose.sail-worktree.yaml` is present in the worktree and tells the agent to run
  `sail-worktree teardown` first. (`teardown` deletes that marker on success, so the retry
  passes.)
- **Half-finished setup**: the agent creates/enters a worktree and stops before wiring the Sail
  infra. The `PostToolUse` hook on `EnterWorktree` injects a reminder to run
  `sail-worktree adopt` right away.

## Install (per consuming Laravel project)

```
sails install-hooks [dir]
```

Idempotent: it creates `.claude/settings.json` if absent and merges both hook entries into an
existing one (jq required for the merge), leaving every other key — and `settings.local.json` —
alone. `sails adopt` and the worktree's `create`/`adopt` warn when the hook is missing.

### Manual fallback

Only needed when the project already has a `.claude/settings.json` and jq is not installed
(without the file, the command writes it either way). Merge this in yourself — or into
`~/.claude/settings.json` for all projects — adjusting the path to this repo:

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
- Escape hatch: `SWT_GUARD_DISABLE=1` in the environment skips all checks.
- If orphans already exist (teardown was skipped before the hook was installed), sweep them
  with `sail-worktree prune` (dry-run; add `--force` to remove).
