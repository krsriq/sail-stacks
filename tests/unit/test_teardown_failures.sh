# teardown when MySQL is unreachable: failed drops keep the wired marker and print the resume
# command, --force-unwire always escapes, and an unlistable children query is not "no children".
# Docker/MySQL/git seams are stubbed in subshells; assertions run in the parent shell so the
# runner counts them.

_tf_tmp="$(mktemp -d)"
_tf_main="$_tf_tmp/main"
_tf_wt="$_tf_tmp/trees/wtslug"
_tf_branch='feature/teardown-failure'
mkdir -p "$_tf_main" "$_tf_wt"
printf 'DB_DATABASE=myapp\n' > "$_tf_main/.env"
printf 'DB_CONNECTION=mysql\nTEST_DB_DATABASE=testing\nDB_DATABASE="${TEST_DB_DATABASE}"\n' > "$_tf_main/.env.testing"
printf 'COMPOSE_PROJECT_NAME=wtslug\nDB_DATABASE=myapp_wtslug\nSWT_TEST_DB_DATABASE=testing_wtslug\n' > "$_tf_wt/.env"

_tf_log="$_tf_tmp/calls.log"
_tf_marker="$_tf_wt/compose.sail-worktree.yaml"

_tf_teardown_run() { # DROP_RC ARGS... -> runs cmd_teardown with db_drop returning DROP_RC
  local drop_rc="$1"; shift
  : > "$_tf_log"
  printf 'services: {}\n' > "$_tf_marker"
  (
    SWT_MAIN_DIR="$_tf_main"
    resolve_wt_branch() { printf '%s\t%s\n' "$_tf_wt" "$_tf_branch"; }
    dc_wt()       { :; }
    docker()      { :; }
    db_drop()     { printf 'DROP:%s\n' "$1" >> "$_tf_log"; return "$drop_rc"; }
    db_exec_sql() { printf 'SQL:%s\n' "$1" >> "$_tf_log"; return "$drop_rc"; }
    cmd_teardown "$@"
  ) 2>&1
}

# --- (a) failed drops: marker kept, resume command printed, non-zero exit ---
_tf_rc=0
_tf_out="$(_tf_teardown_run 1)" || _tf_rc=$?
assert_eq 1 "$_tf_rc"                                                     "teardown with failed drops exits non-zero"
assert_eq yes "$([[ -f "$_tf_marker" ]] && echo yes || echo no)"          "failed drops keep compose.sail-worktree.yaml"
assert_contains "$_tf_out" "could not drop DB myapp_wtslug"               "the failed runtime DB drop is reported"
assert_contains "$_tf_out" "sail-worktree teardown $_tf_branch"           "the resume command is printed"
assert_contains "$_tf_out" "sail-worktree teardown $_tf_branch --force-unwire" "the escape hatch is printed"

# --- (b) --force-unwire escapes regardless of the drop failures ---
_tf_rc=0
_tf_out="$(_tf_teardown_run 1 --force-unwire)" || _tf_rc=$?
assert_eq 0 "$_tf_rc"                                                     "--force-unwire exits 0 despite failed drops"
assert_eq no "$([[ -f "$_tf_marker" ]] && echo yes || echo no)"           "--force-unwire removes compose.sail-worktree.yaml"
assert_contains "$_tf_out" "warning: unwired with --force-unwire"         "--force-unwire warns about the leftovers"
assert_contains "$_tf_out" "torn down Sail infra"                         "--force-unwire still reports the teardown"

# --- (c) an unlistable children query is a failure, not zero children ---
_tf_out="$( (
  db_exec_sql() { return 1; }
  db_drop_test_children testing_wtslug || true
  printf 'FLAG=%s\n' "${SWT_DROP_FAILED:-0}"
) 2>&1 )"
assert_contains "$_tf_out" "could not list the parallel test DBs of testing_wtslug" "an unreachable MySQL warns instead of reporting no children"
assert_contains "$_tf_out" "FLAG=1"                                       "the failed children query propagates the drop failure"

# --- (d) regression: a successful teardown unwires and exits 0 ---
_tf_rc=0
_tf_out="$(_tf_teardown_run 0)" || _tf_rc=$?
assert_eq 0 "$_tf_rc"                                                     "a successful teardown exits 0"
assert_eq no "$([[ -f "$_tf_marker" ]] && echo yes || echo no)"           "a successful teardown removes compose.sail-worktree.yaml"
assert_contains "$_tf_out" "torn down Sail infra"                         "a successful teardown reports success"
assert_contains "$(cat "$_tf_log")" "DROP:myapp_wtslug"                   "a successful teardown drops the worktree DB"

# --- cleanup reports the failed drops instead of claiming success ---
_tf_rc=0
_tf_out="$( (
  SWT_MAIN_DIR="$_tf_main"
  SWT_WORKTREE_DIR="$_tf_tmp/gone"
  _teardown_infra() { SWT_DROP_FAILED=1; }
  git() { case "$*" in *'worktree remove'*) return 1;; esac; return 0; }
  cmd_cleanup --force "$_tf_branch"
) 2>&1 )" || _tf_rc=$?
assert_eq 1 "$_tf_rc"                                                     "cleanup with failed drops exits non-zero"
assert_contains "$_tf_out" "sail-worktree prune --force"                  "cleanup points at prune to sweep the leftover DBs"

rm -rf "$_tf_tmp"
