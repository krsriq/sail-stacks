# sails — reference

Details for cases off the happy path (see `SKILL.md`). Flags are also in `sails --help`.

## Commands

- `sails up [dir] [-d] [--db-port <n>]` — ensure proxy, adopt on first run, boot (foreground
  unless `-d`). Stops a pre-adoption plain-`sail` stack first so `:80` is free for the proxy.
- `sails adopt [dir] [--force] [--db-port <n>]` — wire only, no boot. `--force` re-picks
  ports; a plain re-run reuses persisted ones. Re-run `adopt` after changing `SAILS_ROUTES`
  / `SAILS_PUBLISH` (or after a sails upgrade) to regenerate the marker.
- `sails down [dir]` — stop the project (proxy and other projects untouched).
- `sails list` — every adopted project: slug, dir, running?, URLs, DB port (+ nested worktrees).
- `sails release [dir]` — down + un-wire: `.env` reverted from `.env.sails-backup`
  (surgically — user edits kept), marker removed. Plain `sail up` works again afterwards.
- `sails proxy up|down|status` — manage the shared Traefik proxy directly.
- `sails poweroff` — stop ALL running sails projects + the proxy.
- `sails install-hooks [dir] [--force]` — wire the worktree guard (`PreToolUse[ExitWorktree]` +
  `PostToolUse[EnterWorktree]`) into the project's `.claude/settings.json`. Idempotent;
  creates the file if absent, merges into an existing one (needs jq). `adopt` / `create`
  warn when neither file has it.
- `sails install-hooks --user` — same, once, into `~/.claude/settings.json` for every project
  (rejects `[dir]` and `--force`). The guard is inert outside wired worktrees and non-Sail
  projects, so global is safe; a project-level install then reports it's already covered and
  writes nothing — `--force` writes the project file regardless.
- `sails teardown [--force-unwire]` — failed DB drops (MySQL down) keep the worktree wired and
  exit non-zero; `--force-unwire` unwires anyway so `ExitWorktree` isn't blocked, leaving the
  databases for `sails prune` (which sees them as orphans only once the worktree is removed).
- `sails cleanup <branch> --force` — also works after the worktree directory was deleted: the
  container and DB names are recomputed from the branch. It refuses when the path that branch
  would have used belongs to another worktree (slugs are many-to-one), and never touches the
  branch itself in that recovery mode.

Inside a git worktree, `up`/`down`/`adopt`/`dev`/`ports`/`teardown`/`cleanup` auto-forward to
`sails worktree`; `list`/`proxy`/`poweroff`/`release` stay sails-global.

## What full auto actually does

Regenerated on every `up`/`adopt`; `.env` is the single source of truth. Everything reduces
to two primitives:

- **Routes** (HTTP by hostname via Traefik): the app at `http://<slug>.localhost`, plus —
  only if the project actually has them — Reverb (`reverb.<slug>.localhost`, detected via
  `REVERB_*` keys in `.env`), the Mailpit dashboard (`mailpit.<slug>.localhost`, detected
  via the compose service), and every `SAILS_ROUTES` entry.
- **Publishes** (raw TCP on `127.0.0.1`): every `ports:` entry the base compose declares,
  kept loopback-bound. A `'${VAR:-default}'` host port resolves from `.env`; an **unset**
  var gets a unique free port allocated (seeded from its compose default, collision-checked
  against every `*_PORT` value of every adopted project and against bound host ports) and
  persisted to `.env`. MySQL's port comes from a hash-seeded band (33000–33899) so it never
  sits near a host MySQL; override with `--db-port`. Publishes that Traefik already routes
  (the app's `:80`, Sail's `'${FORWARD_REVERB_PORT:-8080}:8080'`) are dropped as redundant.

So: no `mysql` service → no DB port, no MySQL wiring (SQLite/Statamic projects just work);
extra compose-declared ports (second Vite server, Redis, object storage) each get their own
unique loopback port with zero config.

## SAILS_ROUTES — extra HTTP services by hostname

```
SAILS_ROUTES="pads=etherpad:9001,storage=rustfs:9001"
```

Each `sub=service:port` attaches that compose service to the proxy network, drops its host
publishes, and serves it at `http://<sub>.<slug>.localhost`. App-facing URLs (e.g.
`ETHERPAD_PUBLIC_URL`) stay the project's own `.env` concern. Malformed entries are skipped
with a warning. In a **worktree**, these services aren't duplicated — the worktree app
reaches the main stack's copy over the shared network.

## SAILS_PUBLISH — when the compose file lies about ports

Symptom: **white screen + browser console CORS / "Module source URI is not allowed" errors
on `http://localhost:5173/@vite/client`** (or any port nothing listens on). Cause: the app's
real dev-server port differs from what its compose publish resolves to — typically a
`vite.config.js` that hardcodes `port: 5173` while the compose declares
`'${VITE_PORT:-5173}:${VITE_PORT:-5173}'` and sails has set `VITE_PORT` to something unique.

**Preferred fix — repair the project** so config and compose agree (then no sails config at
all is needed):

```js
// vite.config.js
import { defineConfig, loadEnv } from 'vite'
export default ({ mode }) => {
    const env = loadEnv(mode, process.cwd(), '')
    return defineConfig({
        server: { port: Number(env.VITE_PORT ?? 5173), strictPort: true },
        // ...
    })
}
```

(For a second Vite server, read its own var, e.g. `VITE_SITE_PORT`.) Re-run `sails adopt`.

**Fallback — declare the truth** when the project can't be changed:

```
SAILS_PUBLISH="5173,5174"
```

Publishes exactly `127.0.0.1:<p>:<p>` for each listed port on the app service, replaces all
auto-derived app publishes, and leaves `VITE_PORT` untouched. Legacy alias: `SAILS_VITE_PORTS`.
Note these ports are then **not** unique across projects — two concurrently running projects
must not both hardcode 5173.

## If something fails

- `up`/`adopt` warns a hand-rolled `compose.override.yaml` is now **inert**: expected —
  `COMPOSE_FILE` deliberately loads only base + `compose.sails.yaml` so stale Traefik labels
  can't duplicate routers. Relay the printed guidance; don't re-add it to `COMPOSE_FILE`.
- Port already allocated at boot: another (possibly non-sails) container holds it. `sails
  list` + `docker ps` to find it; `sails adopt <dir> --force` re-picks this project's ports.
- Hostname 404s / connection refused: `sails proxy status`, then `sails proxy up`.
- App container can't reach mysql/redis: those stay on the base `sail` network — if the
  stack predates adoption, `sails down <dir> && sails up <dir> -d` to recreate with the
  merged config.
- Wrong/stale wiring suspected: re-run `sails adopt <dir>` (regenerates the marker from
  `.env` + base compose); `--force` if ports themselves are the problem.
- To hand a project back to plain Sail: `sails release <dir>` — verify `COMPOSE_FILE` is
  gone from `.env` afterwards.
