# sail-worktree — Design

**Date:** 2026-06-26
**Status:** Approved, ready for implementation planning

## Problem

Working on Laravel + Sail (Docker) feature branches in git worktrees is painful: each
worktree tends to boot its *own* full Sail stack (MySQL, Redis, Mailpit, rustfs…), which
causes host port conflicts and a lot of fiddly setup. In practice this burns a large share
of an AI agent's context just getting a worktree to run, so worktrees rarely get used.

We want a small, **no-extra-dependency** helper that creates and tears down worktrees that
"just work", plus a thin skill so Claude reaches for it instead of improvising with raw
`git worktree`.

## Goals

- Create a ready-to-use worktree with a single command.
- Reuse the main checkout's running infrastructure instead of duplicating it.
- Clean up completely (container, DB, worktree) with a single command.
- Zero config files; everything discovered at runtime.
- No runtime to install beyond what a Sail dev already has (git, docker, bash).

## Non-goals

- Replacing `laravel-worktrees` (Composer package) or `sailor` (Go binary). This is a
  deliberately smaller, dependency-free reimplementation of the useful subset.
- Multi-database-engine support beyond what the project uses (MySQL first; the design does
  not preclude adding pgsql later but does not build it).
- Hardlink/copy-on-write dependency sharing (noted as a future `--link` option, not built).

## Core decisions (resolved during brainstorming)

| Decision | Choice |
|----------|--------|
| Isolation model | **Shared infra, app-only.** Main runs the full stack; each worktree runs only its `laravel.test` container. |
| Language | **Bash.** No runtime to install; YAML handled via a generated override file, not in-place patching. |
| Commands | `create`, `cleanup`, `list`, `up`, `down`, `ports`. (`open` dropped — YAGNI.) |
| DB on create | **Clone main's data** (`mysqldump \| mysql`) by default; `--fresh` does empty + `migrate` instead. |
| Claude integration | **Thin skill wrapper** that directs Claude to this script. |
| Worktree location | Sibling dir, default `../<project>-trees/<slug>`. |
| Touching main | **Never.** The worktree references main's existing Docker network as external. |

## Architecture — the core trick

The main checkout runs the full stack as usual (`sail up -d`): MySQL, Mailpit, rustfs, etc.
on its `sail` bridge network (Docker-named `<project>_sail`).

A worktree runs **only its `laravel.test` app container**, and that container **joins main's
existing network as an external network**. So `DB_HOST=mysql` inside the worktree resolves
directly to main's MySQL container by its network alias.

```
main:   [mysql][mailpit][rustfs][app:80]   <- sail up -d, network: <project>_sail
            |        |       |
  ==========+========+=======+========= <project>_sail network
            |
worktree-a: [app:8080]   joins <project>_sail as external; own DB schema, own ports
worktree-b: [app:8081]   joins <project>_sail as external; own DB schema, own ports
```

**Consequence:** we never modify the main checkout. Main's network already exists once
`sail up -d` is running; the worktree simply references it. No patching, no `init` step, no
separately-created "shared" network. (This is simpler than sailor's own plan, which patches
the main compose and creates a `sail_shared` network.)

### Network detection
The naive `<project>_<first-network-key>` guess is wrong when a project sets an explicit
`networks.*.name`, defines multiple networks, or names its app network something other than
`sail`. The network is therefore **resolved from the running main stack**, not guessed:

1. Determine the active compose file in the main checkout (`compose.yaml`,
   `compose.override.yaml`, `docker-compose.yml`, … — see "Compose file detection" below).
2. From the main checkout, inspect the network the app service actually uses:
   `docker compose ps -q <app_service>` → `docker inspect` that container →
   `.NetworkSettings.Networks` keys; pick the non-`bridge`/`host` network. (Equivalently,
   `docker compose config` exposes the resolved network name including any explicit `name:`.)
3. Also capture the **network key** the app service uses in the base compose (the YAML key,
   e.g. `sail`) — the override redefines that key as external. To stay zero-dependency, this
   defaults to `SWT_NETWORK_KEY` (default `sail`, which covers every standard Sail project)
   rather than parsing YAML; auto-detection from `docker compose config` is a best-effort
   refinement, not required.
4. Allow explicit overrides via `SWT_NETWORK` (resolved name) and `SWT_NETWORK_KEY` (YAML key)
   for unusual setups.
5. Verify the network exists (`docker network ls`) before starting a worktree; if absent,
   error with a clear "is the main stack running? (`sail up -d`)" message.

This handles explicit `networks.*.name`, multiple networks, and non-`sail` app networks.

### Database service detection
MySQL commands target the DB service by name. v1 reads the service name from `DB_HOST` in
main's `.env` (the standard Sail value is `mysql`) rather than hard-coding `mysql`, so a
project with a renamed service still works. **v1 supports MySQL/MariaDB only** — `DB_CONNECTION`
must be `mysql`/`mariadb`; PostgreSQL is out of scope (the script errors clearly if it sees
`pgsql`).

### Compose file detection
Sail projects vary: some use `compose.yaml`/`compose.override.yaml`, others
`docker-compose.yml`/`docker-compose.override.yml`. The script detects the base compose
filename present in the checkout (`SWT_COMPOSE_FILE` overrides). All `docker compose`
invocations pass explicit `-f` flags rather than relying on filename auto-pairing.

Because explicit `-f` flags **disable** Compose's auto-loading of a project's own override,
the flag set must reconstruct it: `-f <base> [-f <project-override>] -f compose.sail-worktree.yaml`.
If the project ships its own `compose.override.yaml` / `docker-compose.override.yml`, it is
detected and inserted *before* ours (so ours wins), preserving any mounts/env/build args the
project relies on. Ours is always last.

## Components

Single bash script `sail-worktree` with subcommands. Internally organised as small functions
so each piece is independently understandable/testable:

- **discovery** — locate git common dir, main checkout, main project name, network name, DB
  credentials (read from main `.env`), and enumerate existing worktrees
  (`git worktree list --porcelain`).
- **ports** — allocate the next free `APP_PORT` / `VITE_PORT` / `REVERB_SERVER_PORT` from the
  base ports (8200 / 5274 / 8090). A candidate is accepted only if it is **both** absent from
  every worktree `.env` (plus main) **and** not currently bound on the host
  (`ss -ltn` / `docker ps --format '{{.Ports}}'`). Two reasons the `.env`-only scan from the
  reference tools is insufficient: (a) `REVERB_SERVER_PORT` defaults to 8080 via Compose
  *without ever appearing in `.env`*, so main's Reverb silently occupies 8080 — hence the
  `APP_PORT` base is 8200, clear of it; (b) an unrelated process may hold a port. The residual
  TOCTOU race between two concurrent `create`s is acceptable for single-developer use and
  documented, not locked against.
- **env** — copy main `.env`, then set per-worktree overrides, preserving comments
  (key-replace where the key exists; append where it doesn't). Mechanics matter:
  - Use `|` as the `sed` delimiter (values contain `/`, e.g. `APP_URL=http://…`), anchor every
    pattern as `^KEY=` (so `APP_PORT` doesn't also hit `FORWARD_APP_PORT`), and avoid `&` issues
    by writing replacements via a literal-safe path (slug values are `[a-z0-9_]` so safe, but
    state the rule). Replace **all** occurrences of a key (a malformed `.env` with a duplicate
    key leaves no stale copy).
  - Appends must be newline-safe: ensure the file ends in `\n` before appending, and append with
    `printf '%s\n'` (a bare `echo >>` onto a no-trailing-newline file mangles the last line).
  - CRLF: `^KEY=.*` still matches CRLF lines (the `.*` eats the `\r`); a replaced line becomes
    LF among CRLF neighbours, which Laravel's dotenv tolerates. Acceptable, noted.
  - A small set of editing helpers (`env_set KEY VALUE`, `env_get KEY`) keeps this in one place
    and makes the rules testable without Docker.
- **db** — create/drop the worktree schema and clone data via `docker compose exec` against
  the **main** checkout's MySQL (service name from `DB_HOST`). Uses the **root** account
  because the app user typically lacks `CREATE DATABASE`/`DROP DATABASE`. Root's password is
  passed via the `MYSQL_PWD` environment variable inside the container, not on the command
  line — `docker compose exec -T -e MYSQL_PWD="$ROOTPW" mysql mysqldump -uroot …` — where
  `$ROOTPW` is `DB_PASSWORD` from main's `.env` (the standard Sail compose sets
  `MYSQL_ROOT_PASSWORD=${DB_PASSWORD}`). Every `exec` in a pipe uses `-T` (no TTY); the script
  runs `set -o pipefail` so a failed `mysqldump` fails the whole clone instead of silently
  feeding an empty stream into `mysql`. The dump uses
  `mysqldump --single-transaction --no-tablespaces` for a consistent, lock-light,
  re-importable snapshot.
- **compose** — write the worktree override file from a template and build the `$MAIN_CF` /
  `$WT_CF` flag sets. The list of infra services to disable via `profiles:` is **not** parsed
  from YAML by hand — it's `docker compose -f <base> config --services` minus the app service
  (`grep -vxF "$SWT_APP_SERVICE"`), which is Compose-version-stable.
- **deps** — copy `vendor/` and `node_modules/` (`cp -a`); create the gitignored writable dirs;
  and append `compose.sail-worktree.yaml` to the worktree's `.gitignore` if absent (it must not
  be committed: `grep -qxF … || printf '\n%s\n' … >> .gitignore`).
- **commands** — `create`, `cleanup`, `list`, `up`, `down`, `ports` glue the above together.

## Naming & slug

The branch name is normalised once into a **slug** reused for the directory, Compose project
name, DB name, and Redis prefix — but those targets have different constraints, so the slug is
deliberately conservative:

- Lowercase the branch, replace any run of non-`[a-z0-9]` with `_`, strip leading/trailing `_`.
  Result matches `[a-z0-9_]+`, valid for Compose project names and MySQL identifiers alike.
- If the slug starts with a digit, prefix `wt_` (some `docker compose` versions reject a
  leading-digit project name; `[a-z]` first char is always safe).
- The DB name `<maindb>_<slug>` must stay within MySQL's 64-char identifier limit, and
  `<maindb>` is itself variable-length. So the slug is truncated to
  `min(40, 64 - len(maindb) - 1)` chars; when truncated, append `_` + a short **deterministic**
  hash of the full branch name (first 6 hex of its checksum, no time/random input) to keep it
  unique.
- DB identifiers are still **backtick-quoted** in every MySQL statement, defensively.

Example: `Feature/Foo-Bar` → slug `feature_foo_bar` → dir `…-trees/feature_foo_bar`,
project `feature_foo_bar`, DB `` `sc_international_feature_foo_bar` ``.

## Command behaviour

**Notation:** `$MAIN_CF` = the compose `-f` flag set for the **main** checkout
(`-f <base> [-f <project-override>]`); `$WT_CF` = the flag set for a **worktree**
(`-f <base> [-f <project-override>] -f compose.sail-worktree.yaml`). Every `docker compose`
call below uses one of these and runs with the relevant directory as the compose context.

### `create <branch> [--fresh] [--base <ref>] [--no-up]`

**Pre-flight (before any mutation):** resolve main checkout + discovery; verify the main
stack's network exists *and* MySQL is reachable
(`docker compose $MAIN_CF exec -T -e MYSQL_PWD="$ROOTPW" <dbsvc> mysqladmin -uroot ping`);
verify the branch/worktree/DB don't already collide. Only if all pass do we start mutating.
This makes the common failure (main stack down) abort cleanly with nothing created.

1. Create the worktree. If the branch already exists:
   `git worktree add <dir> <branch>`. If it's new: `git worktree add -b <branch> <dir> <base>`
   (`<base>` from `--base`, else current HEAD). Existence is tested with
   `git show-ref --verify --quiet refs/heads/<branch>`. `dir = <SWT_WORKTREE_DIR>/<slug>`.
2. Copy main `.env`; override:
   - `COMPOSE_PROJECT_NAME=<slug>`, allocated `APP_PORT` / `VITE_PORT` / `REVERB_SERVER_PORT`,
     `APP_URL=http://localhost:<APP_PORT>`, `DB_DATABASE=<maindb>_<slug>`.
   - **Redis isolation** is more than one key: `REDIS_PREFIX=<slug>_` (cache/session keys),
     `CACHE_PREFIX=<slug>` (cache store), and `REDIS_QUEUE=<slug>` (queue list keys — these do
     **not** honour `REDIS_PREFIX`, so without this a worktree worker could dequeue main's
     jobs). `APP_KEY` is **kept** (it must match to read the cloned, encrypted data — see
     Operational notes for the trade-off).
   - **Conditional, only if the key already exists in main's `.env`:** append `localhost:<APP_PORT>`
     to `SANCTUM_STATEFUL_DOMAINS` (otherwise a Sanctum SPA on the new port gets 419s), and set
     `SESSION_DOMAIN` to match if it pins a port. **Do not** touch the *client-side* Reverb vars
     (`REVERB_HOST`, `REVERB_PORT`, `VITE_REVERB_*`): they should keep pointing at **main's**
     Reverb (host `localhost`, port 8080), since Reverb runs only on main. Only the *server-side*
     `REVERB_SERVER_PORT` is reallocated (to dodge the host-port bind conflict — see below).
3. Copy `vendor/` and `node_modules/` from main (so no install step is needed). `cp -a`
   (preserve symlinks; do **not** `cp -L`).
4. `mkdir -p storage/framework/{cache,sessions,views} storage/logs bootstrap/cache`. If the
   app serves uploads from the local `public/storage` symlink (not the case for an S3/rustfs-only
   project like the reference), also run `php artisan storage:link` in-container after boot.
5. Create the worktree DB on main's MySQL (root account, backtick-quoted name). First create
   the empty schema (the dump pipe below carries no `CREATE DATABASE`, so the target must exist):
   `docker compose $MAIN_CF exec -T -e MYSQL_PWD="$ROOTPW" <dbsvc> mysql -uroot -e
   "CREATE DATABASE \`<newdb>\`;"`. Then, unless `--fresh`, clone main's data (with
   `set -o pipefail`):
   `docker compose $MAIN_CF exec -T -e MYSQL_PWD="$ROOTPW" <dbsvc> mysqldump -uroot
   --single-transaction --no-tablespaces <maindb> | docker compose $MAIN_CF exec -T
   -e MYSQL_PWD="$ROOTPW" <dbsvc> mysql -uroot <newdb>` (both `exec`s against **main**;
   `<dbsvc>` from `DB_HOST`). `--fresh` stops after the empty schema; migration is deferred
   to step 7.
6. Write the worktree override file (see template below).
7. Start and finish setup:
   - With `--no-up`: do **not** start the container. Print the exact follow-up commands the
     user must run to finish — `sail-worktree up <branch>`, plus (when `--fresh`)
     `docker compose $WT_CF exec laravel.test php artisan migrate`. This avoids leaving a
     `--no-up --fresh` worktree with an empty, unmigrated DB and no stated next step.
   - Otherwise: `docker compose $WT_CF up -d --no-deps laravel.test` in the worktree
     (`--no-deps` keeps the worktree's own infra from starting). Wait for the app container to
     be ready (poll `docker compose $WT_CF exec laravel.test php artisan --version` until it
     succeeds or a timeout) before any in-container command. For `--fresh`, then run
     `docker compose $WT_CF exec laravel.test php artisan migrate` (in-container — no host PHP).
     Finally print the app URL **and** a reminder that the frontend needs
     `docker compose $WT_CF exec laravel.test npm run dev` (see Operational notes / Vite).

**Partial-state on failure:** steps 1–7 are mutating. If a step fails mid-flow, the script
reports what was created and prints the exact `sail-worktree cleanup <branch>` command to roll
it back, rather than attempting fragile auto-rollback. (Pre-flight catches the common cases
before this point.)

### `cleanup <branch> [--force] [--keep-db] [--delete-branch]`

Conservative by default — it must not silently discard work.

1. Resolve worktree dir from branch.
2. Since the branch is **kept by default**, only **uncommitted changes** block teardown
   (`git status --porcelain` non-empty → refuse unless `--force`); the worktree/container/DB
   are disposable but uncommitted edits are not. Unpushed commits / no upstream do **not**
   block here — the commits survive in the kept branch. (Without this, the normal
   `create <new-branch>` → `cleanup` path would demand `--force` for every never-pushed local
   branch.) The unmerged/unpushed check applies only to `--delete-branch` (step 6).
3. Stop the container. If `compose.sail-worktree.yaml` still exists, run
   `docker compose $WT_CF down --remove-orphans`; if it was already removed, fall back to
   `docker rm -f <slug>-laravel.test-1` (the verified Compose v2 container name: project slug +
   service name with its literal dot + `-1`). The external (main) network is left intact;
   the override redefines an existing key as external, so no stray `<slug>_*` network is
   created (verified) and none needs removing.
4. Drop the worktree DB on main's MySQL unless `--keep-db`. If MySQL is unreachable, warn and
   continue (don't block teardown).
5. `git worktree remove` (uses `--force` only when the user passed `--force`).
6. The branch is **kept by default**. `--delete-branch` deletes it with safe `git branch -d`,
   which refuses a branch not merged into its upstream/HEAD; only `--force --delete-branch`
   escalates to `-D`.

### `list`
Parse `git worktree list --porcelain`. The **first entry is the main checkout** — label it
`main` and don't expect worktree-specific keys in its `.env`. (Identify it as the first
porcelain entry, *not* by comparing against `git rev-parse --git-common-dir`, which points at
the `.git` metadata dir — typically `<main>/.git` — not the worktree path.) For each
*managed* worktree (identified by the presence of `compose.sail-worktree.yaml`), read `.env`
(`APP_PORT`, `VITE_PORT`, `DB_DATABASE`) and determine running status via
`docker ps --filter name=<slug>-laravel.test --format '{{.Names}}' | grep -xF '<slug>-laravel.test-1'`
— the `--filter` is a **substring** match (it would also catch other projects), so the exact
`grep -xF` is required (`<slug>` is the worktree's `COMPOSE_PROJECT_NAME`). Print a table:
branch, dir, app port, DB, status.

### `ports`
Same discovery as `list`; print the port-allocation map (branch → app/vite/reverb ports).

### `up` / `down`
`docker compose $WT_CF up -d --no-deps laravel.test` / `docker compose $WT_CF down`
in the resolved worktree dir. Lets a worktree be parked (RAM/ports freed) without destroying it.

## Worktree override file

Written under a **distinct** filename (`compose.sail-worktree.yaml`) — *not* the conventional
`compose.override.yaml`/`docker-compose.override.yml` — for two reasons: (a) filename
auto-pairing is exact and differs between `compose.yaml` and `docker-compose.yml` projects, so
we never rely on it; (b) a distinct name avoids clobbering a project's own existing override
file. Every command passes it explicitly: `docker compose -f <base> -f compose.sail-worktree.yaml …`.

```yaml
# <netkey> is the network key the app service already uses in the base compose
# (e.g. `sail`); <resolved-network> is main's running network from "Network detection".
networks:
  <netkey>:
    external: true
    name: <resolved-network>
services:
  # each detected infra service (mysql, mailpit, rustfs, redis, …) gets:
  mysql:
    profiles: ["swt-disabled"]   # never started in a worktree, even via bare `docker compose up`
```

The override does two things: **redefine the app's existing network key as external**, and
**disable every infra service via a `profiles:` tag**.

Why redefine the network key rather than add a new `mainnet` entry to the app's `networks`
list — *empirically verified with `docker compose config` + `up` on v2.40.3:*

- Service-level `networks` lists **merge by appending**, not replacing. Adding `mainnet` would
  leave the app on **both** `mainnet` *and* its own freshly-created `<slug>_<netkey>` network,
  contradicting the app-only model and littering stray networks.
- Redefining the **top-level network key** the app already references (`sail`) as
  `external: true; name: <resolved-network>` makes the app's unchanged `networks: [sail]`
  resolve straight to main's network. Verified result: the worktree app attaches to **only**
  main's network, and **no `<slug>_sail` network is created**. The base's `driver: bridge`
  lingers in the merged config but is ignored under `external: true` (no error at `up`).

Infra isolation uses two complementary belts:

- `--no-deps` at `up` time is the primary mechanism for the tool's own `up`/`create`.
- `profiles:` protects against a developer (or Claude) running a bare `docker compose up -d` in
  the worktree, which would otherwise boot a conflicting second infra stack. (`profiles` is a
  mapping key, unaffected by sequence-merge questions — unlike clearing `depends_on`, whose
  multi-file merge behaviour is version-dependent and which we therefore do **not** rely on.)

Ports stay driven by the worktree `.env` (`APP_PORT`, `VITE_PORT`, `REVERB_SERVER_PORT`), so no
port overrides are needed here.

## Error handling

- **Pre-flight on `create`** (before any mutation): main network missing or MySQL unreachable
  → clear error naming the expected network and the `sail up -d` remedy; nothing is created.
- Branch/worktree/DB already exists → caught in pre-flight; abort with guidance (`cleanup`
  first, or pick another name).
- **Mid-flow failure on `create`** (after mutation has begun): report what was created and
  print the exact `sail-worktree cleanup <branch>` recovery command; no fragile auto-rollback.
- `cleanup`: refuse a dirty worktree without `--force`; if MySQL is unreachable, warn and
  continue teardown (don't block on a missing DB).
- Port exhaustion (no free port in range) → explicit error.
- `cleanup`, `up`, `down`, `list`, `ports` are safe to re-run and tolerate already-removed
  pieces. `create` is **not** idempotent after a partial failure: re-running hits the
  "already exists" pre-flight and aborts. The remedy is the printed `cleanup` command, then
  `create` again (a `--resume` mode is possible future work, not v1).
- **Strict-mode discipline.** The script runs `set -euo pipefail`, so every existence/lookup
  that legitimately returns non-zero must be guarded (in an `if`, or `… || true`), never left
  bare: `grep -q '^KEY='` (append-if-absent), `git show-ref --verify --quiet` (new branch),
  `docker network ls | grep -q` (network absent), `ss -ltn | grep -q :PORT` (port free), and
  `docker compose $WT_CF ps -q laravel.test` (returns exit 0 with **empty** output when nothing
  runs — callers must test the string, not just `$?`).
- Bare `docker compose up -d` in a worktree: the `profiles:`-disabled infra plus base
  `depends_on` is a no-op on the tested Compose v2.40.3 (the dependency on a profile-excluded
  service is skipped). Behaviour on older v2.x may warn; the tool's own paths always use
  `--no-deps`, so this only affects a developer running raw compose by hand.

## Zero-config + escape hatches

No config file. Optional environment-variable overrides:

| Var | Default | Purpose |
|-----|---------|---------|
| `SWT_WORKTREE_DIR` | `<parent>/<project>-trees` | Where worktrees are created. |
| `SWT_APP_PORT_BASE` | `8200` | Base for `APP_PORT` allocation (clear of Reverb's default 8080). |
| `SWT_VITE_PORT_BASE` | `5274` | Base for `VITE_PORT` allocation. |
| `SWT_REVERB_PORT_BASE` | `8090` | Base for `REVERB_SERVER_PORT` allocation. |
| `SWT_APP_SERVICE` | `laravel.test` | App service name in the compose file. |
| `SWT_COMPOSE_FILE` | auto-detected | Base compose filename (e.g. `compose.yaml` vs `docker-compose.yml`). |
| `SWT_NETWORK` | resolved from running stack | Main Docker network (resolved name) the worktree app joins. |
| `SWT_NETWORK_KEY` | `sail` | Compose **network key** the override redefines as external. |

## Deliverables

1. **`sail-worktree`** — a single bash script, installed to `~/.local/bin/sail-worktree`,
   reusable across all Sail projects.
2. **`sail-worktree` skill** — directs Claude to the script instead of improvising.
   - **File:** `~/.claude/skills/sail-worktree/SKILL.md` (or project-local
     `.claude/skills/sail-worktree/SKILL.md`). Markdown body with YAML frontmatter; the
     required keys are `name` and `description` (matching the other skills on this machine).
   - **`description` must encode the trigger** (that's what the model matches on), e.g.
     *"Use when starting isolated branch/feature work in a Laravel Sail (Docker) project — creates
     and tears down git worktrees that reuse the main stack's infra. Use instead of raw `git
     worktree`."*
   - **Body sections:** Trigger (a base compose file defines a `laravel.test`/`sail-*` service
     *and* the task wants an isolated branch env); Decision tree (new work →
     `sail-worktree create <branch>`, `--fresh` when realistic data isn't needed; inspect →
     `list`/`ports`; park/resume → `down`/`up`; done → `sail-worktree cleanup <branch>`, never
     `git worktree remove` by hand); Failure path (main stack down → `sail up -d` first; mid-flow
     failure → run the exact `cleanup` command the script printed, then retry; never fall back to
     hand-rolled `git worktree` + a second full stack); Relay (surface the printed app URL and
     `npm run dev` reminder). Include one worked example invocation + its expected output summary.

The script also supports `--help`/`-h` (per-subcommand usage), a bare-invocation usage
summary, and `--version`.

## Operational notes (documented behaviour, not bugs)

These are real consequences of the shared-infra model. The script documents them in `--help`
and the skill relays the relevant ones; it does not try to engineer them all away in v1.

- **Main-stack restart breaks attachments.** `sail down && sail up -d` on main recreates the
  `<project>_sail` network with a new ID; already-running worktree containers stay attached to
  the old (now-gone) network and lose MySQL/Redis/etc. Recovery is a `sail-worktree up` in the
  worktree (re-`up` reconnects it to the current network). The script detects this case in
  `up`/`list` (container's network ID ≠ current network ID) and prints a clear hint.
- **Frontend needs a dev server.** `create` copies `node_modules/` but does not build or run
  Vite. The browser app isn't fully usable until `docker compose $WT_CF exec laravel.test
  npm run dev` runs in the worktree (the post-create message says so). This also assumes
  `vite.config.js` reads `VITE_PORT` for `server.port`; if a project hard-codes 5173, HMR on a
  worktree's reassigned `VITE_PORT` won't connect — called out so the user can fix their vite
  config. A `--build-assets` convenience flag is possible future work.
- **Redis isolation is configured but partial by nature.** `REDIS_PREFIX` + `CACHE_PREFIX` +
  `REDIS_QUEUE` (set per worktree) cover cache, sessions, and queues; anything writing
  hard-coded Redis keys outside Laravel's prefixing won't be isolated.
- **`APP_KEY` is shared.** Required so the worktree can decrypt main's cloned data. Trade-off:
  encrypted cookies/sessions are interchangeable between main and a worktree open in another
  tab on the same host, which can confuse auth state while debugging. Documented, not changed.
- **Shared rustfs / object storage.** File uploads from all worktrees land in main's bucket
  under main's credentials — by design (infra is shared). Expect cross-worktree visibility.
- **Background work is manual.** Queue workers, the scheduler, and Reverb are not started per
  worktree; run them explicitly when needed, e.g.
  `docker compose $WT_CF exec laravel.test php artisan queue:work --queue=<slug>`.
- **Manual Reverb is unreachable on a worktree's reassigned port.** The base compose maps
  `${REVERB_SERVER_PORT:-8080}:8080` — the *container* side is hard-coded 8080. We reallocate
  the worktree's `REVERB_SERVER_PORT` only to avoid the host-port bind conflict with main; but
  if you then start Reverb inside the worktree it binds the reassigned port while Docker only
  forwards to container 8080, so it's unreachable. Making manual Reverb work in a worktree
  requires the project's compose to map both sides (`${REVERB_SERVER_PORT}:${REVERB_SERVER_PORT}`,
  like Vite) — out of scope since we never touch main's compose.

## Testing approach

- **Discovery / ports / env functions:** unit-style bash tests using temp dirs and fixture
  `.env` / `compose.yaml` files (no Docker needed) — assert correct project/network names,
  next-free port allocation, and comment-preserving `.env` edits.
- **Integration smoke test (manual / opt-in):** against the real `sc-international` stack:
  `create` a throwaway branch, assert the app container is up and reachable on its port and
  that it talks to main's MySQL, then `cleanup` and assert the container, DB, and worktree are
  gone. Gated so the suite doesn't require Docker by default.

## Known edge

`cp -a vendor/` is correct but disk-heavy. If a branch changes `composer.lock`, the worktree
needs its own `composer install`. v1 ships plain copy (simple, correct); a `--link`
(hardlink, fast, shared inodes) option is noted as future work, not built now.

## Future work (explicitly out of scope for v1)

- `--link` hardlink dependency sharing.
- PostgreSQL support.
- Lock-file diffing to auto-run `composer install` / `npm install` only when needed.
