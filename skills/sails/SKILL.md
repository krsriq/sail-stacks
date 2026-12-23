---
name: sails
description: MUST use to start, finish or remove a git worktree or isolated branch in a Laravel Sail project (instead of `git worktree`), to clean up leftover worktree containers or databases, to set up, release or run several Sail projects side by side with `sails`, or when `sail up` hits a port conflict.
---

# sails

One CLI for running *more sails*: worktrees of one project side by side, and whole projects
side by side — all sharing one Traefik proxy, all conflict-free. **Applies when:** the repo
is a Laravel Sail project (base compose defines a `laravel.test` / `sail-*` service and
`.env` exists). Worktree subcommands run via `sails worktree <cmd>` (alias `wt`) — the
verbatim form, and the one to use when a flat spelling is ambiguous.

## Start a worktree

1. `EnterWorktree`
2. `sails adopt`

No `EnterWorktree` tool: `sails create <branch>` instead of both steps, then `cd` to the path it prints.

## Finish a worktree

1. `ExitWorktree` with `action: "keep"`. If it says no session is active, go on.
2. In the main checkout: `sails cleanup <branch>` (`git worktree list` shows the branch).

This deletes the folder, container and databases. The branch is deleted only if it is merged.

## Worktree rules

- Never remove a worktree any other way: no `action: "remove"`, no `git worktree remove`, no `rm`.
- If a `sails` command fails, show the user its message and wait. Never commit, discard, unlock or use `--force`
  without their yes.
- If leftovers are listed, finish your task, then ask the user whether to delete them. If yes, run the command shown.

## Running commands

Use `./vendor/bin/sail <artisan|npm|test|...>`: adoption wired `COMPOSE_FILE` into `.env`,
so plain `sail` picks up the override (shared network, no second stack) and runs as the
`sail` user. **Never** use raw `docker compose exec laravel.test …` — it runs as **root**
and leaves root-owned files the host can't delete, which breaks cleanup.

Tell the user the app URL `sails` prints, and any warning word for word.

## Main projects (side-by-side stacks)

To run a *main checkout* alongside other projects at `http://<project>.localhost`:

```
sails up <dir> -d
```

**Full auto — do not pre-configure anything.** sails derives services and ports from the
project's own compose file and `.env`; a fresh Laravel + Sail project adopts with zero
configuration, and DB-less or multi-Vite projects are handled automatically. Surface the
printed URLs. `sails down` stops, `sails list` shows all, `sails release <dir>` un-wires.
Two `.env` keys cover what auto can't know (`SAILS_ROUTES`, `SAILS_PUBLISH`) → reference.md.

## Invariants

- **Never hand-edit `compose.sails.yaml` / `compose.sail-worktree.yaml`** — regenerated on
  every `up`/`adopt`. Persist changes in `.env` or the base compose.
- Un-wire only via the CLI: `sails cleanup <branch>` (worktree), `sails release <dir>`
  (project) — never by deleting files by hand.

## Off the happy path

- **Worktrees** → read `worktrees.md` (this skill dir) when you hit: **no `EnterWorktree`** →
  standalone `sails create` flow; **browser /
  Playwright / UI verification** → `sails dev`; **Traefik-native mode** (hostname URLs);
  **websockets/Reverb** not working; **something failed** or main was restarted;
  **leftovers** (orphaned containers/DBs, "database already exists"); other commands (`list`, `ports`, `down`/`up`, flag meanings).
- **Projects** → read `reference.md` when you hit: white screen / CORS on `@vite/client`;
  an extra container (Etherpad, MinIO console, …) needing a URL → `SAILS_ROUTES`; hardcoded
  Vite ports → fix-the-project snippet or `SAILS_PUBLISH`; port collisions, proxy
  management, `poweroff`, `--force`, `--db-port`.
