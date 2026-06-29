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

## Two ways to set up — prefer the harness flow
There are two paths. **Default to the harness flow** when you're an agent driving this in a
session that has `EnterWorktree`: it relocates *this* session into the worktree (conversation
preserved), so cwd, git context, and `@`-mention all become worktree-scoped — which is the
only way the user can `@`-mention worktree files. Use the standalone path only when there's no
harness (plain CLI use).

**Harness flow (preferred):**
1. `EnterWorktree` (harness tool) — creates and enters a worktree; the session is now rooted in it.
2. `sail-worktree adopt` — run it *in the worktree*; wires the Sail infra (DB, ports, COMPOSE_FILE,
   compose override, frontend build, container up) onto the dir the harness made. Flags: `--fresh`,
   `--no-up`, `--no-build` (same meanings as `create`).
3. Do the work — you're already cwd'd in the worktree; edits, plans, and tests all land there.
4. `sail-worktree teardown` — stop the container + drop the DB. **Run this BEFORE removing the
   worktree** (it reclaims root-owned files while the container is up).
5. `ExitWorktree` (harness tool) — removes the worktree + branch.

**Standalone flow (no harness):**
- `sail-worktree create <branch>` makes *and* enters nothing — it can't move your session, so after
  it succeeds **`cd` into the printed worktree path** and treat it as your project root (plans,
  edits, tests there). **`cd` back to the main checkout before `cleanup`** (can't remove a worktree
  your shell sits in). Flags: `--fresh` (empty migrated DB vs. clone), `--no-up`, `--no-build`.
- Done: `sail-worktree cleanup <branch>` (NEVER `git worktree remove` by hand).

Either way, `create`/`adopt` run `npm run build` so the test suite renders Inertia pages out of
the box.

## Other commands
- Inspect: `sail-worktree list` / `sail-worktree ports`.
- Park / resume: `sail-worktree down [<branch>]` / `sail-worktree up [<branch>]` — branch is
  optional; from inside the worktree, run them bare and they act on the current branch.
- Live dev stack (Vite HMR + queue + reverb + schedule): `sail-worktree dev [<branch>]`.
- Re-wire in place (regenerate `compose.sail-worktree.yaml`, e.g. after a `sail-worktree` upgrade or
  a `teardown`): `sail-worktree adopt --force` — reuses the existing DB instead of recreating it.

## If something fails
- "main app not running" / "MySQL unreachable": run `sail up -d` in the main checkout, retry.
- Mid-flow failure: `create` prints a `sail-worktree cleanup <branch> --force` recovery command;
  `adopt` prints `sail-worktree teardown`. Run the one it printed, then retry. Do not fall back to
  hand-rolled `git worktree` + a second full stack.
- After the user runs `sail down && sail up -d` on main: run `sail-worktree up <branch>` to
  reconnect the worktree to the recreated network.

## Running commands in the worktree
From inside the worktree, use `./vendor/bin/sail <artisan|npm|test|...>` — `create`/`adopt` wire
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

If `create`/`adopt` warns that `compose.yaml` forwards Reverb via `${REVERB_SERVER_PORT}`, **surface
that to the user**: websockets/real-time won't work in the worktree (its pages cross-subscribe
to the main stack) until the project's compose forwards Reverb via `'${FORWARD_REVERB_PORT:-8080}:8080'`
instead. It's a one-line project change the tool can't make automatically. Backend tests are
unaffected. **This caveat applies to ports-mode worktrees only** — in Traefik-native mode
(below), websockets route over the Traefik reverb hostname regardless of the forward shape, so
the warning doesn't apply there.

## Traefik-native worktrees
If the project opts into the shared Traefik `proxy` network (and that network is up), worktrees
route through Traefik instead of `localhost:<port>`: `create`/`adopt` print a hostname URL like
`http://<slug>.<project-domain>` (and Reverb at `reverb.<slug>.<project-domain>`). No
`/etc/hosts` edits are needed — `*.localhost` resolves to loopback automatically. If the project
wants Traefik but the `proxy` network isn't up, the tool warns and falls back to the ports mode
above; set `SWT_DISABLE_TRAEFIK=1` to force ports mode regardless.

## Relay to the user
Surface the printed app URL — in Traefik-native mode this may be a hostname (e.g.
`http://<slug>.<project-domain>`) rather than `localhost:<port>`. Backend-only worktrees need
nothing further; for browser work point the user (or yourself) at `sail-worktree dev <branch>`
above.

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
