---
name: sails
description: MUST use when starting OR finishing isolated branch/feature work in a Laravel Sail (Docker) project — creates and tears down git worktrees that reuse the main stack's infra (MySQL/Redis/Mailpit) instead of booting a second stack. Use instead of raw `git worktree`. ALSO covers running MAIN Sail projects side by side (hostname routing via a shared Traefik proxy, auto-unique ports) — use instead of raw `sail up` when projects run concurrently or `sail up` hits a port conflict. Triggers on "start a worktree", "isolated branch", parallel feature work in a Sail repo, "close/remove/tear down the worktree", leftover worktree containers, AND on "set up sails", "adopt this project", "run these projects in parallel", port-conflict errors on :80/:3306/:5173, "release from sails".
---

# sails

One CLI for running *more sails*: worktrees of one project side by side, and whole projects
side by side — all sharing one Traefik proxy, all conflict-free. **Applies when:** the repo
is a Laravel Sail project (base compose defines a `laravel.test` / `sail-*` service and
`.env` exists). Worktree subcommands forward to the bundled `sail-worktree` backend — never
call that binary directly; `sails worktree <cmd>` (alias `wt`) is the verbatim form when a
flat spelling is ambiguous.

## Worktrees (the main flow)

Never set up worktrees by hand (`git worktree` + a second `sail up`) — that causes the port
conflicts and wasted setup this tool avoids. In a session with `EnterWorktree`, use this
path — it relocates *this* session into the worktree (conversation preserved), making cwd,
git, and `@`-mention worktree-scoped:

1. `EnterWorktree` — creates and enters the worktree; the session is now rooted in it.
2. `sails adopt` (run *in the worktree*) — wires the shared infra (DB, ports,
   `COMPOSE_FILE`, compose override, container up) onto it, and builds the frontend so
   tests render Inertia pages. It also symlinks gitignored agent config (`CLAUDE.md`,
   `.claude/skills`, …) from the main checkout — never copy those in by hand.
3. Do the work — you're already cwd'd there; edits, plans, tests all land in the worktree.
4. `sails teardown` — stops the container + drops the DB. **Run BEFORE removing the
   worktree** (it reclaims root-owned files while the container is up).
5. `ExitWorktree` — removes the worktree + branch.

**INVARIANT — never call `ExitWorktree` (or remove the worktree any other way) while
`compose.sail-worktree.yaml` exists in it.** That file means live infra: skipping `teardown`
strands a running container and a database. If that already happened, recover with
`sails cleanup <branch> --force` (works after the directory is gone — it recomputes the
container and DB names from the branch), or `sails prune` to sweep every orphan at once
(dry-run; `--force` to remove).

If `teardown` can't reach MySQL it keeps the worktree wired and exits non-zero, so
`ExitWorktree` stays blocked. Escape with `sails teardown --force-unwire` (leaves the
databases; `sails prune` sweeps them once the worktree itself is removed).

## Running commands

Use `./vendor/bin/sail <artisan|npm|test|...>`: adoption wired `COMPOSE_FILE` into `.env`,
so plain `sail` picks up the override (shared network, no second stack) and runs as the
`sail` user. **Never** use raw `docker compose exec laravel.test …` — it runs as **root**
and leaves root-owned files the host can't delete, which breaks cleanup.

Trust the CLI's output: it prints the Ready URL, frontend hint, and (on failure) the
recovery command. Surface the app URL and relay any warning verbatim.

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

- **Worktrees** → read `worktrees.md` (this skill dir) when you hit: **no harness** (plain
  CLI, can't relocate a session) → standalone `sails create`/`cleanup` flow; **browser /
  Playwright / UI verification** → `sails dev`; **Traefik-native mode** (hostname URLs);
  **websockets/Reverb** not working; **something failed** or main was restarted;
  **leftovers** (orphaned containers/DBs, "database already exists") → `prune`,
  `adopt --force`; other commands (`list`, `ports`, `down`/`up`, flag meanings).
- **Projects** → read `reference.md` when you hit: white screen / CORS on `@vite/client`;
  an extra container (Etherpad, MinIO console, …) needing a URL → `SAILS_ROUTES`; hardcoded
  Vite ports → fix-the-project snippet or `SAILS_PUBLISH`; port collisions, proxy
  management, `poweroff`, `--force`, `--db-port`.
