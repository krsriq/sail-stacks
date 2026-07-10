# prune: pure container selection, orphan detection, dry-run vs --force, and the
# teardown marker invariant. Docker/MySQL seams are stubbed in subshells so the
# tests stay pure; assertions run in the parent shell.

# --- swt_wt_containers: keep only containers started with our override ---
_pr_ps_lines="$(printf '%s\t%s\t%s\n' \
  'app_wt-laravel.test-1' '/p/trees/wt' 'compose.yaml,compose.sail-worktree.yaml' \
  'myapp-laravel.test-1'  '/p/myapp'    'compose.yaml,compose.sails.yaml' \
  'proxy-traefik-1'       ''            '' )"
out="$(printf '%s\n' "$_pr_ps_lines" | swt_wt_containers)"
assert_eq 'app_wt-laravel.test-1'$'\t''/p/trees/wt' "$out" "selects only sail-worktree containers"

# --- _dir_is_live_worktree ---
_pr_tmp="$(mktemp -d)"
( git init -q "$_pr_tmp/repo" )
_dir_is_live_worktree "$_pr_tmp/repo" \
  && _swt_report ok "live checkout root is live" || _swt_report fail "live checkout root is live"
_dir_is_live_worktree "$_pr_tmp/gone" \
  && _swt_report fail "missing dir is dead" || _swt_report ok "missing dir is dead"
mkdir -p "$_pr_tmp/plain"
_dir_is_live_worktree "$_pr_tmp/plain" \
  && _swt_report fail "non-git dir is dead" || _swt_report ok "non-git dir is dead"

# --- _orphan_containers: live worktree kept, dead one flagged ---
out="$(
  _docker_wt_ps() { printf '%s\n' "$_pr_ps_lines"; }
  _dir_is_live_worktree() { [[ "$1" == /p/trees/wt ]] && return 1; return 0; }
  _orphan_containers
)"
assert_eq 'app_wt-laravel.test-1'$'\t''/p/trees/wt' "$out" "flags container whose dir is dead"

# --- cmd_prune: fixture main checkout with a .env for maindb ---
_pr_main="$_pr_tmp/main"
mkdir -p "$_pr_main"
printf 'DB_DATABASE=myapp\n' > "$_pr_main/.env"

# Dry run: reports orphans (container + DB), removes nothing.
out="$(
  SWT_MAIN_DIR="$_pr_main"
  _docker_wt_ps() { printf '%s\n' "$_pr_ps_lines"; }
  _dir_is_live_worktree() { return 1; }
  list_worktree_paths() { printf '%s\n' "$_pr_main"; }
  db_exec_sql() { case "$1" in 'SELECT 1;') return 0;; *) printf 'myapp_stale\nmyapp_live\n';; esac; }
  _dbs_in_use() { printf 'myapp\nmyapp_live\n'; }
  docker() { echo "DOCKER-CALLED:$*"; }
  db_drop() { echo "DROP-CALLED:$1"; }
  cmd_prune
)"
assert_contains "$out" 'app_wt-laravel.test-1'  "dry run lists the orphan container"
assert_contains "$out" 'myapp_stale'            "dry run lists the orphan DB"
[[ "$out" == *myapp_live* ]] \
  && _swt_report fail "in-use DB not listed" || _swt_report ok "in-use DB not listed"
assert_contains "$out" 'Dry run'                "dry run says nothing was removed"
[[ "$out" == *DROP-CALLED* || "$out" == *"DOCKER-CALLED:rm"* ]] \
  && _swt_report fail "dry run removes nothing" || _swt_report ok "dry run removes nothing"

# --force: removes the container and drops the DB. cmd_prune silences docker's stdout,
# so the stub records its invocations in a side-effect log instead.
_pr_log="$_pr_tmp/docker.log"
out="$(
  SWT_MAIN_DIR="$_pr_main"
  _docker_wt_ps() { printf '%s\n' "$_pr_ps_lines"; }
  _dir_is_live_worktree() { return 1; }
  list_worktree_paths() { printf '%s\n' "$_pr_main"; }
  db_exec_sql() { case "$1" in 'SELECT 1;') return 0;; *) printf 'myapp_stale\n';; esac; }
  _dbs_in_use() { printf 'myapp\n'; }
  docker() { echo "DOCKER-CALLED:$*" >> "$_pr_log"; }
  git() { case "$1" in -C) return 0;; *) command git "$@";; esac; }
  db_drop() { echo "DROP-CALLED:$1"; }
  cmd_prune --force
)"
assert_contains "$(cat "$_pr_log")" 'DOCKER-CALLED:rm -f app_wt-laravel.test-1' "--force removes the container"
assert_contains "$out" 'DROP-CALLED:myapp_stale'                   "--force drops the orphan DB"
assert_contains "$out" 'prune: complete.'                          "--force reports completion"

# Nothing to do -> says so.
out="$(
  SWT_MAIN_DIR="$_pr_main"
  _docker_wt_ps() { :; }
  db_exec_sql() { case "$1" in 'SELECT 1;') return 0;; *) :;; esac; }
  _dbs_in_use() { printf 'myapp\n'; }
  cmd_prune
)"
assert_contains "$out" 'nothing to prune' "clean state reported"

# --- teardown removes the wired marker (the invariant hooks/prune key on) ---
_pr_wt="$_pr_tmp/wt"
mkdir -p "$_pr_wt"
: > "$_pr_wt/compose.sail-worktree.yaml"
printf 'DB_DATABASE=myapp_wt\nCOMPOSE_PROJECT_NAME=wt\n' > "$_pr_wt/.env"
out="$(
  resolve_wt_branch() { printf '%s\t%s\n' "$_pr_wt" wt-branch; }
  _teardown_infra() { echo "TEARDOWN-CALLED:$1"; }
  cmd_teardown
)"
assert_contains "$out" "TEARDOWN-CALLED:$_pr_wt" "teardown runs infra teardown"
[[ -f "$_pr_wt/compose.sail-worktree.yaml" ]] \
  && _swt_report fail "teardown deletes compose.sail-worktree.yaml" \
  || _swt_report ok   "teardown deletes compose.sail-worktree.yaml"

rm -rf "$_pr_tmp"
