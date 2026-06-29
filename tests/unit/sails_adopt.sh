rd="$(mktemp -d)"; mkdir -p "$rd/proj"
: > "$rd/proj/compose.yaml"
printf 'services:\n  laravel.test:\n    image: x\n' > "$rd/proj/compose.yaml"
printf 'APP_URL=http://localhost\n' > "$rd/proj/.env"

# NB: env overrides and the _host_bound stub live INSIDE the command-substitution
# subshells (so they don't leak to sibling test files sourced in the same runner),
# but the assertions run in the PARENT shell — an assert inside a ( ) subshell
# increments SWT_TESTS_FAIL only in that subshell, so the runner would report green
# even on a real failure (this exact bug was fixed in sails_ports.sh; mirrored here).

slug="$(swt_slugify proj)"

# first resolve allocates a band port
read -r db1 v1 < <(
  SAILS_ROOTS="$rd"; SAILS_ROOTS="$rd"
  _host_bound() { return 1; }
  sails_resolve_ports "$rd/proj" "$slug" 0 ""
)

# persist it in the PARENT shell — a real FILE mutation, so it's visible to the next
# subshell too (env_set writes to the actual .env on disk).
env_set "$rd/proj/.env" FORWARD_DB_PORT "$db1"
env_set "$rd/proj/.env" VITE_PORT "$v1"

# a normal re-run must REUSE the persisted values
read -r db2 v2 < <(
  SAILS_ROOTS="$rd"; SAILS_ROOTS="$rd"
  _host_bound() { return 1; }
  sails_resolve_ports "$rd/proj" "$slug" 0 ""
)
assert_eq "$db1" "$db2"                                "normal re-run reuses persisted DB port"
assert_eq "$v1" "$v2"                                  "normal re-run reuses persisted Vite port"

# explicit --db-port validated + honored
read -r db3 v3 < <(
  SAILS_ROOTS="$rd"; SAILS_ROOTS="$rd"
  _host_bound() { return 1; }
  sails_resolve_ports "$rd/proj" "$slug" 0 33777
)
assert_eq 33777 "$db3"                                 "--db-port override honored"

rm -rf "$rd"

# sails_preflight: rejects a compose-but-no-.env project BEFORE any mutation (spec: all
# preflight before mutation). Assert in the parent shell.
pf="$(mktemp -d)"; printf 'services:\n  laravel.test:\n    image: x\n' > "$pf/compose.yaml"
code=0; sails_preflight "$pf" 2>/dev/null || code=$?
assert_eq 1 "$code"                                    "preflight rejects a project with no .env"
: > "$pf/.env"
code=0; sails_preflight "$pf" 2>/dev/null || code=$?
assert_eq 0 "$code"                                    "preflight passes once .env exists"
rm -rf "$pf"
