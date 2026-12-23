# Private per-worktree test MySQL server: which DB it hosts (worktree_test_server_db), the compose
# service seam (emit_test_server_service / render_*), and the generated .env.testing.

tsv="$(mktemp -d)"

# --- worktree_test_server_db: the DB name tests will use --------------------
mkdir -p "$tsv/php"
printf 'DB_CONNECTION=mysql\nDB_DATABASE=laravel_wt\n' > "$tsv/php/.env"
printf '<phpunit>\n  <php>\n    <env name="DB_DATABASE" value="testing"/>\n  </php>\n</phpunit>\n' > "$tsv/php/phpunit.xml"
assert_eq "testing" "$(worktree_test_server_db "$tsv/php")" "phpunit DB_DATABASE names the test DB"

mkdir -p "$tsv/dist"
printf 'DB_CONNECTION=mysql\n' > "$tsv/dist/.env"
printf '<phpunit><php><env name="DB_DATABASE" value="testing_dist"/></php></phpunit>\n' > "$tsv/dist/phpunit.xml.dist"
assert_eq "testing_dist" "$(worktree_test_server_db "$tsv/dist")" "phpunit.xml.dist counts when there's no phpunit.xml"

mkdir -p "$tsv/envonly"
printf 'DB_CONNECTION=mysql\nDB_DATABASE=laravel_wt\n' > "$tsv/envonly/.env"
printf '<phpunit><php><env name="APP_ENV" value="testing"/></php></phpunit>\n' > "$tsv/envonly/phpunit.xml"
assert_eq "laravel_wt" "$(worktree_test_server_db "$tsv/envonly")" "falls back to the .env DB name .env.testing inherits"

mkdir -p "$tsv/sqlite"
printf 'DB_CONNECTION=mysql\n' > "$tsv/sqlite/.env"
printf '<phpunit><php><env name="DB_CONNECTION" value="sqlite"/><env name="DB_DATABASE" value=":memory:"/></php></phpunit>\n' > "$tsv/sqlite/phpunit.xml"
assert_status 1 worktree_test_server_db "$tsv/sqlite"

mkdir -p "$tsv/pinned"
printf 'DB_CONNECTION=mysql\n' > "$tsv/pinned/.env"
printf '<phpunit><php><env name="DB_HOST" value="mysql"/><env name="DB_DATABASE" value="testing"/></php></phpunit>\n' > "$tsv/pinned/phpunit.xml"
assert_status 1 worktree_test_server_db "$tsv/pinned"
assert_contains "$(worktree_test_server_db "$tsv/pinned" 2>&1)" "pins DB_HOST" "warns when phpunit pins DB_HOST"

# --- host alias: unique per worktree, DNS-safe -------------------------------
assert_eq "my-feature-mysql-test" "$(swt_test_server_host my_feature)" "alias is the DNS label + service"

# --- emit_test_server_service / render_*: only with the seam set ------------
assert_eq "" "$(emit_test_server_service sail)" "no seam => no test server service"
seam() { SWT_TEST_SERVER_IMAGE='mysql:8.4' SWT_TEST_SERVER_HOST='wt-mysql-test' SWT_TEST_SERVER_DB='testing' "$@"; }
svc="$(seam emit_test_server_service sail)"
assert_contains "$svc" "  mysql-test:"                 "emits the service"
assert_contains "$svc" "image: 'mysql:8.4'"            "uses main's DB image"
assert_contains "$svc" "MYSQL_DATABASE: 'testing'"     "creates the test DB"
assert_contains "$svc" "      - /var/lib/mysql"        "data on tmpfs"
assert_contains "$svc" "          - wt-mysql-test"     "reachable by the per-worktree alias"
assert_contains "$svc" "-h127.0.0.1"                   "healthcheck pings over TCP"
case "$(render_override sail net laravel.test mysql)" in
  *mysql-test*) assert_eq no yes "plain render must not emit a test server" ;;
  *)            assert_eq ok ok  "plain render has no test server" ;;
esac
assert_contains "$(seam render_override sail net laravel.test mysql)" "  mysql-test:" "render_override adds the test server"
assert_contains "$(seam render_traefik_override sail net laravel.test proxy proxy \
                     h.localhost reverb.h.localhost h-localhost 8080 mysql)" "  mysql-test:" "traefik override adds the test server"

# Merge-validate onto a base whose own mysql is profiled out (no daemon needed for `config`).
mtmp="$(mktemp -d)"
cat > "$mtmp/compose.yaml" <<'EOF'
services:
  laravel.test:
    image: nginx
    networks: [sail]
    depends_on: [mysql]
  mysql:
    image: mysql:8.4
    networks: [sail]
networks:
  sail:
    driver: bridge
EOF
seam render_override sail real_net laravel.test mysql > "$mtmp/compose.sail-worktree.yaml"
if cfg="$( cd "$mtmp" && docker compose -f compose.yaml -f compose.sail-worktree.yaml config 2>&1 )"; then
  assert_contains "$cfg" "mysql-test:"   "merged config has the test server"
  assert_contains "$cfg" "wt-mysql-test" "merged config keeps the alias"
else
  case "$cfg" in
    *"docker compose"*|*"not found"*|*"unknown"*) skip_test "compose config unavailable" ;;
    *) assert_eq "valid compose" "$cfg" "merged override must be valid compose" ;;
  esac
fi
rm -rf "$mtmp"

# --- render_env_testing: .env with only the connection redirected -----------
printf 'APP_KEY=base64:abc\nDB_CONNECTION=mysql\nDB_HOST=mysql\nDB_PORT=3306\nDB_DATABASE=laravel_wt\nDB_USERNAME=sail\nDB_PASSWORD=secret\n' > "$tsv/.env"
envt="$(render_env_testing "$tsv/.env" wt-mysql-test)"
assert_eq "$SWT_ENV_TESTING_MARKER" "$(head -n1 <<<"$envt")" "starts with the ownership marker"
assert_contains "$envt" "APP_KEY=base64:abc"      "keeps the rest of .env"
assert_contains "$envt" "DB_HOST=wt-mysql-test"   "points at the private server"
assert_contains "$envt" "DB_USERNAME=root"        "connects as root (parallel CREATEs databases)"
assert_eq "1" "$(grep -c '^DB_HOST=' <<<"$envt")" "exactly one DB_HOST"
assert_eq "0" "$(grep -c 'DB_PASSWORD=secret' <<<"$envt")" "main's credentials don't leak through"

render_env_testing "$tsv/.env" h > "$tsv/ours"
assert_status 0 env_testing_is_ours "$tsv/ours"
printf 'APP_ENV=testing\n' > "$tsv/theirs"
assert_status 1 env_testing_is_ours "$tsv/theirs"
assert_status 1 env_testing_is_ours "$tsv/missing"

# --- git_exclude: repo-local, idempotent -------------------------------------
if git init -q "$tsv/repo" 2>/dev/null; then
  git_exclude "$tsv/repo" '/.env.testing'
  git_exclude "$tsv/repo" '/.env.testing'
  assert_eq "1" "$(grep -cxF '/.env.testing' "$tsv/repo/.git/info/exclude")" "excluded once"
  touch "$tsv/repo/.env.testing"
  assert_eq "" "$(git -C "$tsv/repo" status --porcelain)" "generated .env.testing is not committable"
else
  skip_test "git unavailable"
fi

rm -rf "$tsv"
