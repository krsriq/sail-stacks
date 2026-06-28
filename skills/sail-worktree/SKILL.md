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

## Running commands in the worktree
From inside the worktree, use `./vendor/bin/sail <artisan|npm|test|...>` — `create` wires
`COMPOSE_FILE` into the worktree `.env`, so plain `sail` picks up the override (shared network,
no second stack) and runs exec as the `sail` user. **Do not** drive the worktree with raw
`docker compose exec laravel.test …`: that runs as **root** and leaves root-owned build/cache
files the host user can't delete, which breaks (and used to silently fake) `cleanup`.

## Relay to the user
Surface the printed app URL, and the `npm run dev` reminder (the frontend needs Vite running
in the worktree). For **test-only** runs that render Inertia/Vite pages, a one-off
`./vendor/bin/sail npm run build` is enough — no dev server needed. Queue workers, the
scheduler, and Reverb are not started automatically.

## Example
```
$ sail-worktree create payments-refactor
==> creating worktree .../myapp-trees/payments_refactor (branch payments-refactor)
==> cloning data from myapp
==> starting app container
Ready:  http://localhost:8200
Commands (from the worktree): cd .../myapp-trees/payments_refactor && ./vendor/bin/sail artisan test
Front end:  (cd .../myapp-trees/payments_refactor && ./vendor/bin/sail npm run dev)
```
