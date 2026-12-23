# sails — worktree reference

Details for worktree cases off the happy path (see `SKILL.md`). All commands shown as
`sails <cmd>` — they forward to `sails worktree`, whose `--help` has the full flag list
(`sails worktree --help`).

## Standalone flow (no harness)

When there's no `EnterWorktree` (plain CLI use), the CLI can't move your session, so drive
it by hand:

- `sails create <branch>` makes the worktree but **enters nothing** — after it succeeds,
  `cd` into the printed worktree path and treat it as your project root (plans, edits,
  tests there).
- `cd` back to the main checkout **before** `sails cleanup <branch>` (can't remove a
  worktree your shell sits in).
- Flags: `--fresh` (empty migrated DB vs. clone), `--no-up`, `--no-build`. Same flags apply
  to `adopt`.

`create`/`adopt` both run `npm run build`, so the test suite renders Inertia pages out of
the box.

## Other commands

- Inspect: `sails list` (also flags orphaned containers) / `sails ports`.
- Park / resume: from inside the worktree, bare `sails down` / `sails up` act on the current
  branch. From the main checkout those names mean the *project*, so target a worktree with
  the verbatim namespace: `sails worktree down <branch>` / `sails worktree up <branch>`
  (alias `sails wt …`).
- Live dev stack (Vite HMR + queue + reverb + schedule): `sails dev [<branch>]`.
- Re-wire in place (regenerate `compose.sail-worktree.yaml`, e.g. after an upgrade or a
  `teardown`, which deletes that file): `sails adopt --force` — reuses the existing DB;
  add `--fresh` to drop it and migrate an empty one instead.
- Leftovers of removed worktrees: `sails prune` lists them. After the user agrees,
  `sails prune --force <name>...` deletes the named ones.
- Stop the infra but keep the worktree: `sails teardown` inside it.

## If something fails

- MySQL or the main app is down: the main stack has to run (`./vendor/bin/sail up -d` in the main checkout). Then run the
  same command again.
- `cleanup` says the worktree is in use, has uncommitted changes, or no worktree has that branch: nothing was
  removed. Show the user the message.
- The worktree folder is already gone: `sails prune` lists what is left.
- `create` or `adopt` failed midway: it prints the command that undoes it. Ask before running one with `--force`,
  then start again. Never fall back to `git worktree` plus a second stack.
- After the user restarts the main stack (`./vendor/bin/sail down`, then `up -d`): run
  `sails worktree up <branch>` to reconnect the worktree to the recreated network.
- `adopt` says the database already exists: ask the user. Keep the old data: `sails adopt --force`. Start empty:
  `sails adopt --force --fresh`.

## Test database

Each worktree runs PHPUnit against its own private `mysql-test` server (tmpfs, started by
`adopt`/`create`/`up`), via a generated `.env.testing` — so test runs in different worktrees
never need serializing, and the project needs no changes. Run tests with the worktree's own
`./vendor/bin/sail`; main's container would use main's test DB. Never edit or commit
`.env.testing` (regenerated on `adopt`, removed on `teardown`). Worktrees wired before this
feature share main's test DB until `adopt --force`.

## Browser / Playwright testing

Before driving the app in a real browser (Playwright, manual UI verification), run
`sails dev <branch>` once. It backgrounds the project's `composer dev` (Vite + queue +
reverb + schedule) inside the container and **returns when Vite is ready** — you do NOT
manage the process yourself, and it stops automatically on `down`/`cleanup`. Requires a
`composer dev` script (default in new Laravel). For **test-only** runs (no browser) you
need nothing extra — `create` already built the manifest; only re-run
`./vendor/bin/sail npm run build` if you change frontend source on the branch.

## Reverb / websockets caveat (ports mode only)

If `create`/`adopt` warns that `compose.yaml` forwards Reverb via `${REVERB_SERVER_PORT}`,
**surface that to the user**: websockets/real-time won't work in the worktree (its pages
cross-subscribe to the main stack) until the project's compose forwards Reverb via
`'${FORWARD_REVERB_PORT:-8080}:8080'` instead. It's a one-line project change the tool
can't make automatically. Backend tests are unaffected. **Ports-mode worktrees only** — in
Traefik-native mode (below), websockets route over the Traefik reverb hostname regardless,
so the warning doesn't apply.

## Traefik-native worktrees

If the project opts into the shared Traefik `proxy` network (and that network is up),
worktrees route through Traefik instead of `localhost:<port>`: `create`/`adopt` print a
hostname URL like `http://<slug>.<project-domain>` (and Reverb at
`reverb.<slug>.<project-domain>`). No `/etc/hosts` edits needed — `*.localhost` resolves to
loopback automatically. If the project wants Traefik but the `proxy` network isn't up, the
tool warns and falls back to ports mode; set `SWT_DISABLE_TRAEFIK=1` to force ports mode.

Surface the printed app URL to the user — it may be a hostname rather than
`localhost:<port>`.

## Example (standalone `create`)

```
$ sails create payments-refactor
==> creating worktree .../myapp-trees/payments_refactor (branch payments-refactor)
==> cloning data from myapp
==> starting app container
Ready:  http://localhost:8200
Work from here now:  cd .../myapp-trees/payments_refactor
  Make this your working dir for the rest of the task — write plans, edit files, and run
  ./vendor/bin/sail <artisan|npm|test|...> here, NOT in the main checkout. (cd back to the
  main checkout before 'sails cleanup payments-refactor'.)
Front end:  assets are pre-built; for HMR / browser work run 'sails dev payments-refactor'.
```
