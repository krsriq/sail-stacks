tmp="$(mktemp -d)"
( cd "$tmp" && git init -q && git -c user.email=t@t -c user.name=t commit -q --allow-empty -m init )
out="$( cd "$tmp" && main_checkout_dir )"
# main_checkout_dir resolves symlinks; compare resolved paths
assert_eq "$(cd "$tmp" && pwd -P)" "$out" "main checkout is the repo root"

# db_service defaults to mysql, honours DB_HOST
echo "DB_HOST=mariadb" > "$tmp/.env"
assert_eq "mariadb" "$(SWT_MAIN_DIR="$tmp" db_service)" "db service from DB_HOST"
rm "$tmp/.env"; : > "$tmp/.env"
assert_eq "mysql" "$(SWT_MAIN_DIR="$tmp" db_service)" "db service default mysql"

# engine guard rejects pgsql
echo "DB_CONNECTION=pgsql" > "$tmp/.env"
assert_status 1 env SWT_MAIN_DIR="$tmp" bash -c 'source bin/sail-worktree; assert_mysql_engine'
rm -rf "$tmp"
