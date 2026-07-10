# Sail Stacks

Run many Laravel Sail stacks on one machine at the same time — without the port
hunting, `.env` juggling, and duplicated infrastructure that normally makes that painful.

Every "main" Sail project wants host port `:80` and its own `FORWARD_DB_PORT`; every
feature branch you want to test side-by-side wants a full copy of the DB, Redis, and
storage. Sail Stacks removes both frictions with one shared Traefik proxy (hostname
routing, no manual ports) and shared infrastructure, wrapped in two small CLIs:

| Tool             | Solves                                          | Use it when                                      |
|------------------|-------------------------------------------------|--------------------------------------------------|
| **`sail-worktree`** | Parallelism **within one project**              | You want to run feature branches side-by-side, each in its own git worktree, sharing the main stack's DB/Redis/storage. |
| **`sails`**         | Parallelism **across separate projects**        | You want several independent "main" Sail projects up at once, each at its own hostname, with zero port bookkeeping. |

Both ship from this one repo, share a common library (`lib/sail-common.sh`) and the same
bundled Traefik proxy (`proxy/`), and follow the same conventions.

## Requirements

| Dependency                           | Min version | Notes                                                                                                                                                                                                         |
|--------------------------------------|-------------|---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| **bash**                             | 4.0         | Ships with most Linux distros; macOS ships bash 3 — install via `brew install bash`                                                                                                                           |
| **git**                              | 2.5         | Required for `git worktree` support                                                                                                                                                                           |
| **Docker Engine**                    | 20.10       | Must include the **Compose V2 plugin** (`docker compose`, not the legacy `docker-compose`)                                                                                                                    |
| **iproute2** (`ss`)                  | any         | Used to detect host-bound ports; standard on Linux. Not available by default on macOS — install via `brew install iproute2mac`, or omit it (port collision detection falls back to `.env`-file scanning only) |
| **GNU coreutils** (`sha1sum`, `sed`) | any         | `sha1sum` and `sed -i` (in-place without a suffix) are GNU-specific. macOS ships BSD `sed` and `shasum` instead — install via `brew install coreutils gnu-sed` and ensure they precede `/usr/bin` on `$PATH`  |
| `awk`, `grep`, `cut`                 | POSIX       | Provided by any standard Linux/macOS environment                                                                                                                                                              |

> **macOS users:** run `brew install bash coreutils gnu-sed iproute2mac` and prepend the GNU tools to your `PATH` as
> Homebrew instructs. Everything else (`git`, Docker Desktop) installs normally.

## Install

```bash
# 1. Symlink the CLIs
ln -s "$PWD/bin/sail-worktree" ~/.local/bin/sail-worktree
ln -s "$PWD/bin/sails"         ~/.local/bin/sails

# 2. Install the Claude Code skill (optional)
ln -s "$PWD/skills/sail-worktree" ~/.claude/skills/
# or
cp -r skills/sail-worktree ~/.claude/skills/

# 3. Enable bash tab-completion for worktree branches (optional)
#    Auto-loaded by bash-completion when named after the command; symlink so
#    the repo stays the source of truth.
mkdir -p ~/.local/share/bash-completion/completions
ln -s "$PWD/completions/sail-worktree" ~/.local/share/bash-completion/completions/sail-worktree
```

Make sure `~/.local/bin` is on your `$PATH`. Both CLIs resolve through the symlink to
find their bundled `lib/` and `proxy/`, so run them via the symlink rather than copying
the scripts out of the repo.

## The shared foundation

Both tools rest on the same two ideas.

**Shared infrastructure.** The heavy services — MySQL, Redis, object storage
(rustfs/MinIO) — are booted once and reused. A `sail-worktree` branch attaches to the
*main stack's* infra on the same Docker network; every `sails` project runs its own
stack but shares the one proxy. Either way you don't pay RAM or boot time per extra stack.

```
Main Sail stack (docker compose up -d)
├── db          (MySQL)       ─── shared ──┐
├── redis                     ─── shared ──┤
├── minio/rustfs              ─── shared ──┤
└── laravel.test (main app)                │
                                           │  same Docker network
Worktree: feature/my-feature               │
└── laravel.test (worktree app) ───────────┘
    port 8200 / vite 5274 / reverb 8090
    compose.sail-worktree.yaml (gitignored)
```

**One shared Traefik proxy.** The repo bundles a Traefik reverse proxy
(`proxy/compose.traefik.yaml`). A single instance is shared across *every* stack on the
machine, reused by role — detection keys on who's actually publishing host `:80` on the
`proxy` Docker network, not duplicated per project. Traefik routes each stack by
hostname (`http://<slug>.localhost`, `reverb.<slug>.localhost`, …); `*.localhost`
resolves to loopback, so there are no `/etc/hosts` edits and no per-stack port
allocation for HTTP traffic. (MySQL is raw TCP, not HTTP-routable, so it still gets a
real host port — see each tool below.)

**ddev coexistence.** Our Traefik owns host `:80`. If a project is also served by
[ddev](https://ddev.com), ddev runs its own Traefik (`ddev-router`) and structurally
contends for `:80` — whichever stack boots first wins the bind. That's a real port
conflict, but it doesn't break detection: Sail Stacks keys on the `proxy` Docker
network's *name*, not on which process is bound to `:80`, so detection stays correct
regardless of boot order.

---

# `sail-worktree`

Run multiple Laravel Sail git worktrees simultaneously without duplicating the shared
infrastructure. Each worktree gets its own app container on a deterministic port (or
hostname, under Traefik) but shares the main stack's database, Redis, object storage,
and Docker network — so you can test a feature branch side-by-side with production
without extra RAM or boot time.

## Commands

| Command                                                    | Description                                                                                                                                                                                                                                                             |
|------------------------------------------------------------|-------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `create <branch> [--fresh] [--base <ref>] [--no-up] [--no-build]` | Create a worktree, start its app container, and run `npm run build` so the test suite renders Inertia pages out of the box. `--fresh` starts from an empty, freshly-migrated database instead of cloning main's data; `--base` sets the git base ref; `--no-up` skips `docker compose up` (and the build); `--no-build` skips just the frontend build. |
| `adopt [--fresh] [--no-up] [--no-build]`                   | Wire the Sail infra (DB, ports, `COMPOSE_FILE`, compose override, frontend build, container up) onto the worktree you're **currently in** — everything `create` does except adding the git worktree. For the harness flow where the worktree was created and entered by `EnterWorktree`. Flags match `create`. Pair with `teardown`. |
| `cleanup <branch> [--force] [--keep-db] [--delete-branch]` | Stop and remove the worktree container, drop its DB, and remove the git worktree. `--force` skips the uncommitted-changes safety check and force-removes the worktree (and, with `--delete-branch`, force-deletes the branch); `--keep-db` preserves the database; `--delete-branch` also removes the git branch. |
| `teardown [<branch>] [--keep-db]`                          | Tear down a worktree's Sail infra (container + database) **without** removing the git worktree — the counterpart to `adopt`, leaving worktree removal to `ExitWorktree`. Defaults to the worktree you're in; `--keep-db` preserves the database. Run it before removing the worktree. |
| `list`                                                     | List all active sail-worktrees, flagging orphaned containers whose worktree dir is gone.                                                                                                                                                                                 |
| `ports`                                                    | Print each worktree branch with its assigned app port.                                                                                                                                                                                                                  |
| `prune [--force]`                                          | Sweep leftovers from skipped teardowns: containers whose worktree dir no longer exists, worktree databases nothing references (sails-adopted neighbours' main DBs are excluded via `SAILS_ROOTS`), and undeletable leftover dirs. Dry-run by default — prints what it found; `--force` removes it. |
| `up [<branch>]`                                            | Start (or restart) the app container for a worktree. Branch is optional — omit it to act on the worktree you're currently `cd`'d into.                                                                                                                                    |
| `down [<branch>]`                                          | Stop the app container for a worktree. Branch optional (defaults to the current worktree).                                                                                                                                                                              |
| `dev [<branch>]`                                           | Background the project's `composer dev` (Vite HMR + queue + reverb + schedule) inside the container, returning once Vite is ready. Branch optional (defaults to the current worktree). Starts the container first if needed. Logs to `storage/logs/swt-dev.log`; stops automatically on `down`/`cleanup`. Requires a `composer dev` script. |
| `--help`                                                   | Show usage.                                                                                                                                                                                                                                                             |
| `--version`                                                | Print version.                                                                                                                                                                                                                                                          |

## Two setup flows: `create` vs. `adopt`

`create` and `adopt` do the same Sail wiring (per-worktree DB, ports, `COMPOSE_FILE`, compose
override, frontend build, container up) — they differ only in **who makes the git worktree**:

- **Standalone — `create` / `cleanup`.** The CLI adds the git worktree (in a sibling
  `<project>-trees/` dir) and removes it. Use this for plain CLI work. Because the CLI can't move
  your shell, `cd` into the printed worktree afterward, and `cd` back out before `cleanup`.
- **Harness — `adopt` / `teardown`.** When an agent drives this in a session with a worktree
  harness, let the harness create *and enter* the worktree (so the session's cwd, git context, and
  editor `@`-mention all become worktree-scoped, with the conversation preserved), then run `adopt`
  inside it to wire the Sail infra. When done, `teardown` (container + DB), then let the harness
  remove the worktree. **Order matters: `teardown` before the worktree is removed**, so root-owned
  files are reclaimed while the container is still up.

Both leave the other's territory alone: `adopt`/`teardown` never call `git worktree add/remove`.

`teardown` deletes `compose.sail-worktree.yaml`, so that file's presence reliably means "infra
wired". Two safety nets build on that invariant, aimed at agents (especially lighter models)
skipping steps:

- **Hook guard** (`hooks/`): a Claude Code `PreToolUse` hook that *blocks* `ExitWorktree` while
  the marker is present ("run `sail-worktree teardown` first"), plus an `EnterWorktree` reminder
  to run `adopt`. See `hooks/README.md` for the settings snippet.
- **`prune`**: if a teardown was skipped anyway, `sail-worktree prune` finds the orphaned
  container/DB (dry run) and `prune --force` removes them.

## Routing: Traefik vs. ports

`sail-worktree` decides, per project, whether to route a worktree through the shared
Traefik proxy or fall back to a bare `localhost:<port>` forward. Detection resolves to
one of three modes:

- **`native`** — the project's compose override opts into Traefik **and** the shared `proxy`
  Docker network is up. The worktree's app (and Reverb, if used) is attached to the `proxy`
  network with `traefik.enable=true` router labels, and the printed URL is a hostname:
  `http://<slug>.<project-domain>` (Reverb at `reverb.<slug>.<project-domain>`). No port
  allocation, no `/etc/hosts` edits.
- **`fallback-warn`** — the project wants Traefik but the `proxy` network isn't up (main stack's
  proxy not started, or genuinely absent). `create`/`adopt` print a warning and fall back to the
  ports mode below.
- **`ports`** — the project has no Traefik override at all. `http://localhost:<port>`.

Set `SWT_DISABLE_TRAEFIK=1` to force ports mode regardless of what the project wants.

## Environment variables

| Variable               | Default                  | Description                                                                             |
|------------------------|--------------------------|-----------------------------------------------------------------------------------------|
| `SWT_WORKTREE_DIR`     | sibling of main checkout | Directory that holds worktree clones.                                                   |
| `SWT_APP_PORT_BASE`    | `8200`                   | Base port for app containers (each worktree gets base + offset).                        |
| `SWT_VITE_PORT_BASE`   | `5274`                   | Base port for Vite HMR.                                                                 |
| `SWT_REVERB_PORT_BASE` | `8090`                   | Base port for Laravel Reverb.                                                           |
| `SWT_APP_SERVICE`      | `laravel.test`           | Name of the app service in your Sail compose file.                                      |
| `SWT_COMPOSE_FILE`     | auto-detected            | Compose filename to use (resolved within each checkout dir), overriding auto-detection. |
| `SWT_NETWORK`          | auto-detected            | Full Docker network name used by the main stack.                                        |
| `SWT_NETWORK_KEY`      | `sail`                   | Compose network key inside the compose file.                                            |
| `SWT_MAIN_DIR`         | auto-detected            | Override the main checkout directory.                                                   |
| `SWT_TRAEFIK_NETWORK`  | `proxy`                  | Full Docker network name of the shared Traefik proxy.                                   |
| `SWT_PROXY_NETWORK_KEY`| `proxy`                  | Compose network key used to attach the worktree app to the proxy network.               |
| `SWT_TRAEFIK_ENTRYPOINT` | `web`                  | Traefik entrypoint name used in the generated router labels.                             |
| `SWT_DISABLE_TRAEFIK`  | unset                    | Set to force ports mode even when the project opts into Traefik and `proxy` is up.       |

## Operational notes

**Main-stack restart.** If you run `sail down` / `sail up` on the main stack,
worktree containers lose their network attachment. Run `sail-worktree up <branch>`
to reconnect each worktree app.

**Running commands.** `create` writes `COMPOSE_FILE` into the worktree `.env`, so
`./vendor/bin/sail …` inside the worktree resolves the override (shared network) and
runs exec as the `sail` user. Prefer it over raw `docker compose exec laravel.test …`,
which runs as **root** and leaves root-owned build/cache files that `cleanup` then has
to chown away via a throwaway container.

**Live dev stack (browser/Playwright work).** `sail-worktree dev <branch>` backgrounds the
project's `composer dev` — Vite HMR, queue worker, reverb, and the scheduler — inside the
container and returns once Vite's dev server is ready. It runs detached (you don't manage the
process), logs to `storage/logs/swt-dev.log`, and is torn down by `down`/`cleanup` since it
lives in the container. **This requires a `composer dev` script** in the project's
`composer.json` — it's the default in new Laravel apps, but if yours predates it (or removed
it), add one or start the services manually with `./vendor/bin/sail`.

**Frontend build at create.** `create` runs `npm run build` (as the `sail` user, non-fatal,
skipped by `--no-build` or `--no-up`, and only when `package.json` has a `build` script) so the
manifest exists and the test suite renders Inertia pages immediately — without it the `@vite`
directive throws and `assertInertia` never resolves. A running dev server (`sail-worktree dev`)
supersedes the built manifest via `public/hot`, so the two don't conflict. Re-run
`./vendor/bin/sail npm run build` only if you change frontend source on the branch.

**IDE metadata after cleanup.** If an IDE (e.g. PhpStorm) has the worktrees directory
indexed, it may re-create the deleted worktree dir with editor metadata (`.idea/`) after
`cleanup`. Harmless — delete the leftover dir if it bothers you.

**Queue workers, scheduler, Reverb.** These are NOT started automatically by `create`; use
`sail-worktree dev` (above) to bring up the full `composer dev` stack, or start individual
services manually inside the worktree when needed.

**Reverb / websockets convention.** For real-time to work in a worktree, the project's
`compose.yaml` must forward Reverb through a dedicated host-side variable:

```yaml
- '${FORWARD_REVERB_PORT:-8080}:8080'
```

— the same `FORWARD_*` shape Sail already uses for `FORWARD_DB_PORT`,
`FORWARD_MAILPIT_PORT`, etc. `create` then sets only `FORWARD_REVERB_PORT` (a unique
host port) and `VITE_REVERB_PORT` (so the browser hits that host port), while
`REVERB_SERVER_PORT`/`REVERB_PORT` stay at `8080` for the in-container bind and publisher.
If your compose still forwards Reverb via `${REVERB_SERVER_PORT}:8080`, that single
variable is overloaded — it's both the host-forward and the container bind, which can't
differ per worktree — so the worktree's pages would silently cross-subscribe to the **main**
stack's Reverb. `create` detects this shape and prints a warning; the override file can't fix
it (Compose appends `ports` lists rather than replacing), so the one-line compose change is
required. Backend tests are unaffected either way.

**Shared object storage.** All worktrees share the same rustfs/MinIO bucket
configured by the main stack. Uploads from any worktree land in the same bucket.

**Shared APP_KEY.** Each worktree inherits `APP_KEY` from the main `.env`. If
you need an isolated key (e.g. to test encryption migrations) copy and edit the
worktree's `.env` before running `sail-worktree up`.

---

# `sails`

Where `sail-worktree` handles branches within one project, `sails` handles the other
axis: **multiple main Laravel Sail projects at once**. Each project normally wants host
port `:80` and its own `FORWARD_DB_PORT`, so running two or three side by side turns into
manual port hunting and `.env` juggling. `sails` routes every project through the shared
Traefik proxy by hostname and auto-allocates a stable MySQL port per project — so any
number of main stacks can be up at once with zero manual port bookkeeping.

## Daily flow

```bash
cd ~/htdocs/my-project
sails up
```

The first `up` adopts the project (wires `.env` + a generated compose override), ensures the
shared proxy is running, and boots the app in the foreground at `http://my-project.localhost`.
Subsequent `up`s just re-wire from the current `.env` and boot.

## Commands

| Command                                   | Description                                                                                       |
|--------------------------------------------|-----------------------------------------------------------------------------------------------------|
| `up [dir] [-d] [--db-port <n>]`             | Ensure the shared proxy, adopt on first run, boot. Foreground by default; `-d` detaches. `--db-port` pins the MySQL port. |
| `down [dir]`                                | Stop the project's stack (the shared proxy is left running).                                        |
| `adopt [dir] [--force] [--db-port <n>]`     | Wire the project only (no boot). `--force` re-picks ports; `--db-port` pins one explicitly.          |
| `list`                                      | List every project (running or stopped, discovered — no registry): slug, dir, status, URLs, DB port. |
| `release [dir]`                             | Stop the stack and surgically un-wire (`.env` restored, marker + backup removed). `sail` works again. |
| `proxy up\|down\|status`                    | Manage the shared Traefik proxy directly.                                                            |
| `poweroff`                                  | Stop **every** running sails project and then the shared proxy — one command to tear the whole thing down. |
| `--help` / `--version`                      | Show usage / print version.                                                                          |

## Notes

**Worktree passthrough — `sails` is the single entrypoint from inside a worktree.** When you
run `sails` from inside a linked git worktree, the worktree-scoped subcommands — `up`, `down`,
`adopt`, `dev`, `ports`, `teardown`, `cleanup` — auto-forward to `sail-worktree`, so you can
type the shorter `sails dev` (or `sails up`, …) instead of `sail-worktree dev`. It's exact
delegation: `sails dev` in a worktree *is* `sail-worktree dev`, arguments and all. The overlap
commands (`up`/`down`/`adopt`) forward too because they're meaningless as sails-project
operations on a worktree. The genuinely sails-global commands — `list`, `proxy`, `poweroff`,
`release` — never forward; they always act on main sails projects even when your cwd is a
worktree. Detection is by git (a *linked* worktree, not the primary checkout), so nothing
forwards from a main checkout or outside a repo. Set `SAILS_WORKTREE_BIN` if `sail-worktree`
lives somewhere non-default.

**The proxy comes up on its own.** `up` ensures the bundled Traefik proxy is running —
you never start it by hand (`adopt` only wires the project; the proxy comes up on the
first `up`). See [The shared foundation](#the-shared-foundation) for how the one proxy is
reused across every adopted project.

**Hostnames and the auto MySQL port.** Each project gets `http://<slug>.localhost` for the app,
`http://mailpit.<slug>.localhost` for Mailpit, and `reverb.<slug>.localhost` for Reverb — no
`/etc/hosts` edits needed. MySQL still needs a real host port (raw TCP, not HTTP-routable), so
`sails` hash-seeds one per project slug from a fixed band (`33000`–`33899` by default) and walks
past collisions — the same project gets the same port on every machine, and re-running `up`/`adopt`
reuses the persisted port rather than re-picking.

**Plain `sail` keeps working.** Adoption only rewrites known keys in `.env` (`COMPOSE_FILE`,
`APP_URL`, ports, etc.) and adds a generated `compose.sails.yaml`; it never touches
`COMPOSE_PROJECT_NAME` or `DB_DATABASE`. After `up`/`adopt`, `./vendor/bin/sail artisan …` and
friends keep working unmodified — `COMPOSE_FILE` is wired into `.env` so Sail picks up the base
compose file plus the sails override automatically.

**Adapts to the services you actually have.** The generated override only special-cases
services the project's compose defines. A project with **no `mysql` service** (a SQLite or
Statamic app) gets no MySQL override and no reserved DB port — it adopts and boots cleanly
instead of failing on a phantom, image-less `mysql` service. Likewise the Mailpit route is
emitted only when a `mailpit` service exists. Nothing to configure — it's detected from the
base compose.

**Routing extra services (`SAILS_ROUTES`).** Beyond the app/Mailpit, a project may run its own
containers — Etherpad, an object-store console, Adminer, … — that you want reachable by
hostname (and *not* pinned to a fixed host port that collides across parallel projects).
Declare them in `.env`:

```
SAILS_ROUTES="pads=etherpad:9001,storage=rustfs:9001"
```

Each `sub=service:port` makes `sails` attach that service to the shared `proxy` network, drop
its host-port publish, and route `http://<sub>.<slug>.localhost` to `<port>`. So the example
above serves Etherpad at `http://pads.<slug>.localhost` and the rustfs console at
`http://storage.<slug>.localhost`. The app-facing wiring (e.g. `ETHERPAD_PUBLIC_URL`,
`AWS_ENDPOINT`) stays yours to set in `.env` — `sails` only owns the routing. Malformed entries
are skipped with a warning; the rest still apply. In a **worktree**, these extra services aren't
re-run: the worktree app reaches the main stack's copy over the shared network (same as Redis
and object storage), so no per-worktree route is needed.

> **Caveat:** a *stopped* project outside `SAILS_ROOTS` (default `~/htdocs`) is invisible
> to `list` and its reserved MySQL port is not seen by the allocator, so that port could be
> reused. Keep projects under the roots; `up` re-reveals such a project the moment it boots.
