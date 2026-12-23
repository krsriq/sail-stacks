# Sail Stacks

Run many Laravel Sail stacks on one machine at once — no port hunting, no `.env`
juggling, no duplicated infrastructure. One CLI: **`sails`**.

- **Projects side by side** — every main Sail project served at `http://<slug>.localhost`
  through one shared Traefik proxy, all other ports auto-allocated and collision-free.
- **Worktrees side by side** ("more sails") — feature branches as git worktrees that
  attach to the main stack's MySQL/Redis/storage instead of booting a second stack.

## Install

```bash
ln -s "$PWD/bin/sails" ~/.local/bin/sails

# Claude Code skill (optional; covers projects and worktrees)
ln -s "$PWD/skills/sails" ~/.claude/skills/

# Claude Code worktree guard, once for every project (optional)
sails install-hooks --user
```

Run `sails` via the symlink (it resolves its bundled `lib/` and `proxy/` through it), and
make sure `~/.local/bin` is on `$PATH`.

**Requirements:** bash ≥ 4, git ≥ 2.5, Docker with the Compose V2 plugin, and GNU
userland (`sha1sum`, `sed -i`, `ss`). macOS:
`brew install bash coreutils gnu-sed iproute2mac` and let Homebrew's tools precede
`/usr/bin` on `$PATH`.

## Projects

```bash
cd ~/htdocs/my-project
sails up -d     # first run adopts + boots the proxy; serves http://my-project.localhost
```

**Full auto.** The generated override is derived entirely from the project's own compose
file and `.env`: HTTP services (app, Mailpit, Reverb) are routed by hostname through
Traefik, every other declared `'${VAR:-default}:port'` publish is kept on a unique
loopback port (allocated and persisted to `.env` if unset). A fresh Laravel + Sail
project adopts with zero configuration; a DB-less project simply gets no MySQL wiring.
MySQL is raw TCP (not HTTP-routable), so it gets a stable hash-seeded host port per
project. Plain `./vendor/bin/sail …` keeps working after adoption.

Two `.env` keys cover what auto can't know:

- `SAILS_ROUTES="pads=etherpad:9001,…"` — route extra containers by hostname
  (`http://pads.<slug>.localhost`) instead of pinning host ports.
- `SAILS_PUBLISH="5173,5174"` — publish exactly these loopback ports on the app when the
  port truth lives outside the compose file (e.g. a hardcoded Vite port).

See `skills/sails/reference.md` for details and troubleshooting.

## Worktrees

```bash
sails create payments-refactor   # worktree + app container on main's infra; frontend built
sails dev payments-refactor      # background Vite HMR + queue + reverb; returns when ready
sails cleanup payments-refactor  # remove container, databases, folder, and the branch if merged
```

Each worktree gets its own app container (own port or Traefik hostname) but shares the
main stack's database, Redis, object storage, and network. `list` / `ports` inspect,
`adopt` / `teardown` wire and unwire a worktree created externally (e.g. by an agent harness —
see `hooks/` for a guard against removing it while wired). `cleanup` refuses a worktree that is
dirty or in use by a session. `create`, `adopt` and `cleanup` also list leftovers of worktrees
removed some other way; `prune --force <name>...` deletes them.

Tests are the exception: each worktree gets a private, tmpfs-backed `mysql-test` server (same
image as main's DB) so concurrent PHPUnit runs never wipe each other's schema. sails generates
`.env.testing` (the worktree `.env` with `DB_HOST` pointed at that server, excluded via
`.git/info/exclude`); Laravel reads it only under `APP_ENV=testing`, so the dev app keeps its
cloned DB and the project needs no changes. Skipped for sqlite tests, and when the project ships
its own `.env.testing` (then the older `TEST_DB_DATABASE` injection applies).

Gitignored agent config never reaches a worktree through git, so `create` / `adopt`
symlink it from the main checkout: `CLAUDE.md`, `AGENTS.md`, `.mcp.json`, `.claude/skills`,
`.claude/agents`, `.claude/settings.local.json` — each only if main has it and the worktree
doesn't. Links, not copies: edit a skill in main and every worktree has it. Override with
`SWT_AGENT_CONFIG_PATHS` (space-separated; empty disables).

Worktree subcommands are handled by the bundled `sail-worktree` backend — you never call
it directly. `create`, `cleanup`, `prune`, `dev`, `teardown`, `ports` forward from any
cwd; `up`, `down`, `adopt` forward when your cwd is a linked worktree. The verbatim
namespace `sails worktree <cmd>` (alias `sails wt`) works from anywhere, e.g.
`sails worktree up payments-refactor` to resume a parked worktree from the main checkout.

See `skills/sails/worktrees.md` for the full flows (standalone vs. harness, Traefik-native
mode, Reverb caveat, failure recovery).

## Commands

```
Projects            up [dir] [-d]  ·  down  ·  adopt [--force]  ·  release  ·  list
                    proxy up|down|status  ·  poweroff  ·  install-hooks [dir]|--user
Worktrees           create <branch> [--fresh]  ·  cleanup <branch>  ·  adopt / teardown
                    up|down [<branch>]  ·  dev [<branch>]  ·  list  ·  ports  ·  prune [--force] [<name>...]
Namespace           sails worktree <cmd> …   (alias: sails wt)
```

`sails --help` and `sails worktree --help` have the full flag lists.

## How it works

One Traefik instance (`proxy/compose.traefik.yaml`) is shared across every stack on the
machine and routes by hostname — `*.localhost` resolves to loopback, so there are no
`/etc/hosts` edits. Heavy services boot once: worktrees join the main stack's Docker
network; separate projects run their own stacks behind the one proxy. Generated files
(`compose.sails.yaml`, `compose.sail-worktree.yaml`) are rebuilt on every `up`/`adopt` —
never hand-edit them; persist changes in `.env` or the base compose.

> **Caveat:** a *stopped* project outside `SAILS_ROOTS` (default `~/htdocs`) is invisible
> to `list` and the port allocator until its next `up`. Keep projects under the roots.
