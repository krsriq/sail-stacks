# Per-worktree TEST database isolation: detection (main_test_db), the compose env seam
# (emit_app_test_env / render_*), and the not-wired-yet warnings (warn_test_isolation).

tdb="$(mktemp -d)"

# --- main_test_db: where the test DB name comes from --------------------------
# Parametrized .env.testing — TEST_DB_DATABASE (the injected indirection var) wins.
mkdir -p "$tdb/param"
printf 'DB_CONNECTION=mysql\nTEST_DB_DATABASE=testing\nDB_DATABASE="${TEST_DB_DATABASE}"\n' > "$tdb/param/.env.testing"
assert_eq "testing" "$(main_test_db "$tdb/param")" "main_test_db reads TEST_DB_DATABASE"

# Legacy unparametrized project — falls back to a literal DB_DATABASE.
mkdir -p "$tdb/legacy"
printf 'DB_CONNECTION=mysql\nDB_DATABASE=testing\n' > "$tdb/legacy/.env.testing"
assert_eq "testing" "$(main_test_db "$tdb/legacy")" "main_test_db falls back to literal DB_DATABASE"

# sqlite test connection => no shared mysql test DB to isolate.
mkdir -p "$tdb/sqlite"
printf 'DB_CONNECTION=sqlite\nDB_DATABASE=:memory:\n' > "$tdb/sqlite/.env.testing"
assert_status 1 main_test_db "$tdb/sqlite"

# No .env.testing at all => nothing to do.
mkdir -p "$tdb/none"
assert_status 1 main_test_db "$tdb/none"

# ${...} with no TEST_DB_DATABASE default => unresolvable, skip rather than mint a broken name.
mkdir -p "$tdb/unresolved"
printf 'DB_CONNECTION=mysql\nDB_DATABASE="${TEST_DB_DATABASE}"\n' > "$tdb/unresolved/.env.testing"
assert_status 1 main_test_db "$tdb/unresolved"

# --- emit_app_test_env: the compose seam -------------------------------------
assert_eq "" "$(emit_app_test_env)" "no seam => emits nothing"
assert_contains "$(SWT_APP_TEST_DB=testing_wt emit_app_test_env)" "TEST_DB_DATABASE: 'testing_wt'" "seam emits the env entry"

# --- render_* inject the app environment only when the seam is set ------------
plain="$(render_override sail net laravel.test mysql)"
case "$plain" in
  *environment:*) assert_eq no yes "plain render must not emit an environment block" ;;
  *)              assert_eq ok ok  "plain render has no environment block" ;;
esac
withdb="$(SWT_APP_TEST_DB=testing_wt render_override sail net laravel.test mysql)"
assert_contains "$withdb" "    environment:"                 "render_override adds environment when seam set"
assert_contains "$withdb" "TEST_DB_DATABASE: 'testing_wt'"   "render_override injects the test db name"
ntdb="$(SWT_APP_TEST_DB=testing_wt render_traefik_override sail net laravel.test proxy proxy \
          h.localhost reverb.h.localhost h-localhost 8080 mysql)"
assert_contains "$ntdb" "TEST_DB_DATABASE: 'testing_wt'"     "traefik override injects the test db name"

# Merge-validate the injected override onto a base with its own env (no daemon needed for `config`).
mtmp="$(mktemp -d)"
cat > "$mtmp/compose.yaml" <<'EOF'
services:
  laravel.test:
    image: nginx
    environment:
      WWWUSER: '1000'
    networks: [sail]
  mysql:
    image: mysql
    networks: [sail]
networks:
  sail:
    driver: bridge
EOF
SWT_APP_TEST_DB=testing_wt render_override sail real_net laravel.test mysql > "$mtmp/compose.sail-worktree.yaml"
if ( cd "$mtmp" && docker compose -f compose.yaml -f compose.sail-worktree.yaml config >/dev/null 2>&1 ); then
  cfg="$( cd "$mtmp" && docker compose -f compose.yaml -f compose.sail-worktree.yaml config 2>/dev/null )"
  assert_contains "$cfg" "TEST_DB_DATABASE" "merged override carries TEST_DB_DATABASE"
  assert_contains "$cfg" "WWWUSER"          "merged override preserves the base env (map merge)"
else
  skip_test "compose config unavailable (docker compose not usable)"
fi
rm -rf "$mtmp"

# --- warn_test_isolation: flag setups where injection won't take effect -------
# Clean: .env.testing reads ${TEST_DB_DATABASE} and phpunit doesn't hardcode DB_DATABASE.
mkdir -p "$tdb/clean"
printf 'DB_DATABASE="${TEST_DB_DATABASE}"\n' > "$tdb/clean/.env.testing"
printf '<phpunit><php><env name="APP_ENV" value="testing"/></php></phpunit>\n' > "$tdb/clean/phpunit.xml"
assert_eq "" "$(warn_test_isolation "$tdb/clean" 2>&1)" "silent when parametrized + phpunit clean"

# Literal DB_DATABASE in .env.testing => injection can't win.
mkdir -p "$tdb/litel"
printf 'DB_DATABASE=testing\n' > "$tdb/litel/.env.testing"
assert_contains "$(warn_test_isolation "$tdb/litel" 2>&1)" "won't take effect" "warns on literal .env.testing DB_DATABASE"

# phpunit.xml hardcodes DB_DATABASE => higher precedence, overrides the injection.
mkdir -p "$tdb/phpx"
printf 'DB_DATABASE="${TEST_DB_DATABASE}"\n' > "$tdb/phpx/.env.testing"
printf '<phpunit><php><env name="DB_DATABASE" value="testing"/></php></phpunit>\n' > "$tdb/phpx/phpunit.xml"
assert_contains "$(warn_test_isolation "$tdb/phpx" 2>&1)" "hardcodes" "warns on phpunit.xml DB_DATABASE hardcode"

# --- prune sweep clause: include test bases, EXCLUDE --parallel children ------
w="$(_prune_db_where laravel testing)"
assert_contains "$w" "SCHEMA_NAME LIKE 'laravel\\_%'"    "prune sweeps runtime worktree DBs"
assert_contains "$w" "SCHEMA_NAME LIKE 'testing\\_%'"    "prune sweeps worktree test bases"
assert_contains "$w" "NOT LIKE 'testing\\_test\\_%'"    "prune excludes main's --parallel test DBs"
assert_eq "SCHEMA_NAME LIKE 'laravel\\_%'" "$(_prune_db_where laravel)" "prune omits test clause when no test DB"

# --- db_drop_test_children: drops <base>_test_<n>, anchored on the worktree's own base ---
: > "$tdb/children.sql"
(
  # The real fn pipes db_exec_sql's stderr to /dev/null, so record the SELECT to a file instead.
  db_exec_sql() { printf '%s\n' "$1" >> "$tdb/children.sql"; printf 'testing_wt_test_1\ntesting_wt_test_2\n'; }
  db_drop()     { printf 'drop:%s\n' "$1"; }
  db_drop_test_children testing_wt
) > "$tdb/children.out"
assert_contains "$(cat "$tdb/children.sql")" "LIKE 'testing_wt\\_test\\_%'" "children drop anchors on the base name"
assert_contains "$(cat "$tdb/children.out")" "drop:testing_wt_test_1"        "drops parallel child 1"
assert_contains "$(cat "$tdb/children.out")" "drop:testing_wt_test_2"        "drops parallel child 2"

rm -rf "$tdb"
