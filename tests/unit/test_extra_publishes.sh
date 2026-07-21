# remap_extra_publishes: per-worktree re-homing of project-custom app publishes, plus the
# shared key-agnostic allocator it rides on. Pure — no Docker, no git (deps are stubbed).
tmp="$(mktemp -d)"

# Deterministic allocation: nothing is host-bound, and the reservation pool is a single fake
# "main" checkout whose .env pins the custom ports (so a worktree must move off them).
_host_bound() { return 1; }                       # override lib's ss probe for the test
_wt_reservation_dirs() { printf '%s\n' "$tmp/main"; }   # override the real (git/sails) source

mkdir -p "$tmp/main"
cat > "$tmp/main/.env" <<'ENV'
VITE_SITE_PORT=5175
ADMIN_PORT=7000
ENV

# Worktree checkout: a Sail-shaped compose with the app service publishing the managed trio
# (skipped) plus two project-custom ports, one hardcoded (unremappable), one unset-no-default.
mkdir -p "$tmp/wt"
cat > "$tmp/wt/docker-compose.yml" <<'YML'
services:
  laravel.test:
    ports:
      - '${APP_PORT:-80}:80'
      - '${VITE_PORT:-5173}:${VITE_PORT:-5173}'
      - '${VITE_SITE_PORT:-5175}:${VITE_SITE_PORT:-5175}'
      - '${ADMIN_PORT:-7000}:7000'
      - '9999:9999'
      - '${NO_DEFAULT_PORT}:1234'
  mysql:
    ports:
      - '${FORWARD_DB_PORT:-3306}:3306'
YML
cat > "$tmp/wt/.env" <<'ENV'
APP_PORT=8200
VITE_PORT=5274
VITE_SITE_PORT=5175
ADMIN_PORT=7000
FORWARD_DB_PORT=33682
ENV

# Shared allocator directly, against the pristine .env (5175/7000 reserved by main + clone):
# a free seed is returned as-is; a reserved seed advances to the next gap.
assert_eq 6000 "$(alloc_generic_port 6000 "$tmp/wt" _wt_reservation_dirs)" "generic: free seed kept"
assert_eq 5176 "$(alloc_generic_port 5175 "$tmp/wt" _wt_reservation_dirs)" "generic: reserved seed advances"

out="$(remap_extra_publishes "$tmp/wt" laravel.test 2>&1)"

# Custom app publishes get their own per-worktree ports (5175 is reserved by main + the clone,
# so it must advance to 5176; likewise 7000 -> 7001).
assert_eq 5176 "$(env_get "$tmp/wt/.env" VITE_SITE_PORT)" "VITE_SITE_PORT re-homed off main's 5175"
assert_eq 7001 "$(env_get "$tmp/wt/.env" ADMIN_PORT)"     "ADMIN_PORT re-homed off main's 7000"

# Managed vars are left exactly as wire_worktree_env set them (not touched by the sweep).
assert_eq 8200 "$(env_get "$tmp/wt/.env" APP_PORT)"  "APP_PORT untouched (managed)"
assert_eq 5274 "$(env_get "$tmp/wt/.env" VITE_PORT)" "VITE_PORT untouched (managed)"

# Infra publishes are inert in a worktree (service disabled) -> never remapped.
assert_eq 33682 "$(env_get "$tmp/wt/.env" FORWARD_DB_PORT)" "FORWARD_DB_PORT untouched (infra svc)"

# The two unremappable shapes are reported loudly rather than silently colliding.
assert_contains "$out" "hardcoded host port '9999:9999'" "guard: warns on hardcoded literal"
assert_contains "$out" 'NO_DEFAULT_PORT is unset'        "guard: warns on unset var, no default"
assert_contains "$out" 'remapped $VITE_SITE_PORT'        "reports the remap it performed"

unset -f _host_bound _wt_reservation_dirs
rm -rf "$tmp"
