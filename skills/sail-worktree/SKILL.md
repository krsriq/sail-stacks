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
  instead of a clone of main's data; `--no-up` to set up without starting; `--no-build` to skip
  the automatic frontend build). `create` runs `npm run build` so the test suite renders Inertia
  pages out of the box.
- Inspect: `sail-worktree list` / `sail-worktree ports`.
- Park / resume: `sail-worktree down <branch>` / `sail-worktree up <branch>`.
- Live dev stack (Vite HMR + queue + reverb + schedule): `sail-worktree dev <branch>`.
- Done: `sail-worktree cleanup <branch>` (NEVER `git worktree remove` by hand).

## After create: work from the worktree
Run `create` from the main checkout (it has to locate the project there). The moment it
succeeds, **`cd` into the printed worktree path and treat it as your project root for the
rest of the task** — write plans, create/edit files, and run tests there. `create` only makes
the worktree on disk; it can't move your session, so if you keep working in the main checkout
your plan files and edits land in the wrong tree (the isolated code lives in the worktree).
**Before `cleanup`, `cd` back to the main checkout** — you can't cleanly remove a worktree your
shell is sitting inside. If a separate, worktree-scoped session picks up the work later, make
sure the plan was written into the worktree so that session can see it.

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

## Browser / Playwright testing
Before driving the app in a real browser (Playwright, manual UI verification), run
`sail-worktree dev <branch>` once. It backgrounds the project's `composer dev` (Vite + queue
+ reverb + schedule) inside the container and **returns when Vite is ready** — you do NOT
manage the process yourself, and it stops automatically on `down`/`cleanup`. Requires a
`composer dev` script (default in new Laravel). For **test-only** runs (no browser) you need
nothing extra — `create` already built the manifest; only re-run `./vendor/bin/sail npm run build`
if you change frontend source on the branch.

If `create` warns that `compose.yaml` forwards Reverb via `${REVERB_SERVER_PORT}`, **surface
that to the user**: websockets/real-time won't work in the worktree (its pages cross-subscribe
to the main stack) until the project's compose forwards Reverb via `'${FORWARD_REVERB_PORT:-8080}:8080'`
instead. It's a one-line project change the tool can't make automatically. Backend tests are
unaffected.

## Relay to the user
Surface the printed app URL. Backend-only worktrees need nothing further; for browser work
point the user (or yourself) at `sail-worktree dev <branch>` above.

## Example
```
$ sail-worktree create payments-refactor
==> creating worktree .../myapp-trees/payments_refactor (branch payments-refactor)
==> cloning data from myapp
==> starting app container
Ready:  http://localhost:8200
Work from here now:  cd .../myapp-trees/payments_refactor
  Make this your working dir for the rest of the task — write plans, edit files, and run
  ./vendor/bin/sail <artisan|npm|test|...> here, NOT in the main checkout. (cd back to the
  main checkout before 'sail-worktree cleanup payments-refactor'.)
Front end:  assets are pre-built; for HMR / browser work run 'sail-worktree dev payments-refactor'.
```
