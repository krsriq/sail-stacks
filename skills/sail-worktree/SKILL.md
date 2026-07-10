---
name: sail-worktree
description: MUST use when starting OR finishing isolated branch/feature work in a Laravel Sail (Docker) project — creates and tears down git worktrees that reuse the main stack's infra (MySQL/Redis/Mailpit) instead of booting a second stack. Use instead of raw `git worktree`. Triggers on "start a worktree", "isolated branch", parallel feature work in a Sail repo, AND on "close/remove/tear down the worktree", "done with this worktree", or leftover worktree containers.
---

# sail-worktree

For Laravel Sail projects, never set up worktrees by hand (`git worktree` + a second `sail up`) — that causes the port
conflicts and wasted setup this tool avoids. Use the `sail-worktree` CLI. **Applies when:** the repo is a Sail project (
base compose defines a `laravel.test` / `sail-*` service) and the task wants an isolated branch.

## Harness flow

In a session with `EnterWorktree`, use this path — it relocates *this* session into the worktree
(conversation preserved), making cwd, git, and `@`-mention worktree-scoped.

1. `EnterWorktree` — creates and enters the worktree; the session is now rooted in it.
2. `sail-worktree adopt` (run *in the worktree*) — wires the Sail infra (DB, ports, `COMPOSE_FILE`,
   compose override, container up) onto it, and builds the frontend so tests render Inertia pages.
3. Do the work — you're already cwd'd there; edits, plans, tests all land in the worktree.
4. `sail-worktree teardown` — stops the container + drops the DB. **Run BEFORE removing the
   worktree** (it reclaims root-owned files while the container is up).
5. `ExitWorktree` — removes the worktree + branch.

**INVARIANT — never call `ExitWorktree` (or remove the worktree any other way) while
`compose.sail-worktree.yaml` exists in it.** That file means live infra: skipping `teardown`
strands a running container and a database. If that already happened, recover with
`sail-worktree prune` (dry-run; `--force` to remove).

## Running commands

Use `./vendor/bin/sail <artisan|npm|test|...>`: `adopt` wired `COMPOSE_FILE` into the worktree
`.env`, so plain `sail` picks up the override (shared network, no second stack) and runs as the
`sail` user. **Never** use raw `docker compose exec laravel.test …` — it runs as **root** and
leaves root-owned files the host can't delete, which breaks `cleanup`.

Trust the CLI's output: it prints the Ready URL, frontend hint, and (on failure) the recovery
command. Surface the app URL and relay any warning verbatim.

## Off the happy path → read reference.md

Load `reference.md` (in this skill dir) when you hit any of these:

- **No harness** (plain CLI, can't relocate a session) → standalone `create`/`cleanup` flow.
- **Browser / Playwright / UI verification** → `sail-worktree dev` (backgrounds the live stack).
- **Traefik-native mode** — hostname URLs instead of `localhost:<port>`.
- **Websockets / Reverb** not working in the worktree.
- **Something failed**, a command warned, or main was restarted (`sail down && sail up -d`).
- **Leftovers** — orphaned containers/DBs from a skipped teardown, or `adopt` says the
  database already exists → `prune` and the `adopt --force` variants.
- **Other commands**: `list`, `ports`, `down`/`up`, `dev`, `adopt --force`, flag meanings.
