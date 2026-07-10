# sail-worktree — reference

Details for cases off the harness happy path (see `SKILL.md`). Command flags are also in
`sail-worktree <cmd> --help`.

## Standalone flow (no harness)
When there's no `EnterWorktree` (plain CLI use), the CLI can't move your session, so drive it by
hand:
- `sail-worktree create <branch>` makes the worktree but **enters nothing** — after it succeeds,
  `cd` into the printed worktree path and treat it as your project root (plans, edits, tests there).
- `cd` back to the main checkout **before** `sail-worktree cleanup <branch>` (can't remove a
  worktree your shell sits in).
- Flags: `--fresh` (empty migrated DB vs. clone), `--no-up`, `--no-build`. Same flags apply to
  `adopt`.
- NEVER `git worktree remove` by hand — always `sail-worktree cleanup <branch>`.

`create`/`adopt` both run `npm run build`, so the test suite renders Inertia pages out of the box.

## Other commands
- Inspect: `sail-worktree list` / `sail-worktree ports`.
- Park / resume: `sail-worktree down [<branch>]` / `sail-worktree up [<branch>]` — branch is
  optional; from inside the worktree, run them bare and they act on the current branch.
- Live dev stack (Vite HMR + queue + reverb + schedule): `sail-worktree dev [<branch>]`.
- Re-wire in place (regenerate `compose.sail-worktree.yaml`, e.g. after a `sail-worktree` upgrade or
  a `teardown`, which deletes that file): `sail-worktree adopt --force` — reuses the existing DB
  instead of recreating it; add `--fresh` to drop it and migrate an empty one instead.
- Sweep leftovers from skipped teardowns (orphaned containers, unreferenced worktree DBs,
  undeletable leftover dirs): `sail-worktree prune` prints what it found (dry run);
  `sail-worktree prune --force` removes it. `list` also flags orphaned containers.

## If something fails
- "main app not running" / "MySQL unreachable": run `sail up -d` in the main checkout, retry.
- Mid-flow failure: `create` prints a `sail-worktree cleanup <branch> --force` recovery command;
  `adopt` prints `sail-worktree teardown`. Run the one it printed, then retry. Do not fall back to
  hand-rolled `git worktree` + a second full stack.
- After the user runs `sail down && sail up -d` on main: run `sail-worktree up <branch>` to
  reconnect the worktree to the recreated network.
- `adopt` says the database already exists: it's leftover from an earlier worktree of the same
  branch. Prefer `adopt --force --fresh` (drop + migrate clean) unless the user wants that old
  data — then `adopt --force` reuses it as-is. Surface which you chose. If several leftovers
  have piled up, run `sail-worktree prune` first.

## Browser / Playwright testing
Before driving the app in a real browser (Playwright, manual UI verification), run
`sail-worktree dev <branch>` once. It backgrounds the project's `composer dev` (Vite + queue
+ reverb + schedule) inside the container and **returns when Vite is ready** — you do NOT
manage the process yourself, and it stops automatically on `down`/`cleanup`. Requires a
`composer dev` script (default in new Laravel). For **test-only** runs (no browser) you need
nothing extra — `create` already built the manifest; only re-run `./vendor/bin/sail npm run build`
if you change frontend source on the branch.

## Reverb / websockets caveat (ports mode only)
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

Surface the printed app URL to the user — in Traefik-native mode it may be a hostname rather than
`localhost:<port>`.

## Example (standalone `create`)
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
