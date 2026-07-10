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

Merge into the project's `.claude/settings.json` (or `~/.claude/settings.json` for all
projects), adjusting the path to this repo:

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
