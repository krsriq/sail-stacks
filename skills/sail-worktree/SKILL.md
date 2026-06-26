---
name: sail-worktree
description: Use when starting isolated branch or feature work in a Laravel Sail (Docker) project — creates and tears down git worktrees that reuse the main stack's infra (MySQL/Redis/Mailpit) instead of booting a second stack. Use instead of raw `git worktree`. Triggers on "work on this in a worktree", "isolated branch", parallel feature work in a Sail repo.
---

# sail-worktree

For Laravel Sail projects, never set up worktrees by hand (`git worktree` + a second
`sail up`) — that causes the port conflicts and wasted setup this tool exists to avoid.
Use the `sail-worktree` CLI.

## When this applies
The repo is a Sail project (a base compose file defines a `laravel.test` / `sail-*` service)
**and** the task wants an isolated branch environment.

## Commands
- New isolated work: `sail-worktree create <branch>` (add `--fresh` for an empty migrated DB
  instead of a clone of main's data; `--no-up` to set up without starting).
- Inspect: `sail-worktree list` / `sail-worktree ports`.
- Park / resume: `sail-worktree down <branch>` / `sail-worktree up <branch>`.
- Done: `sail-worktree cleanup <branch>` (NEVER `git worktree remove` by hand).

## If something fails
- "main app not running" / "MySQL unreachable": run `sail up -d` in the main checkout, retry.
- Mid-flow failure: run the exact `sail-worktree cleanup <branch> --force` command it printed,
  then retry. Do not fall back to hand-rolled `git worktree` + a second full stack.
- After the user runs `sail down && sail up -d` on main: run `sail-worktree up <branch>` to
  reconnect the worktree to the recreated network.

## Relay to the user
Surface the printed app URL, and the `npm run dev` reminder (the frontend needs Vite running
in the worktree). Queue workers, the scheduler, and Reverb are not started automatically.

## Example
```
$ sail-worktree create payments-refactor
==> creating worktree .../myapp-trees/payments_refactor (branch payments-refactor)
==> cloning data from myapp
==> starting app container
Ready:  http://localhost:8200
Front end:  docker compose -f compose.yaml -f compose.sail-worktree.yaml exec laravel.test npm run dev
```
