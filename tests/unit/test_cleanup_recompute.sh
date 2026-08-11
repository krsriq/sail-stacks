# cleanup after the worktree directory is gone: names are recomputed from the branch + main's
# env, both test-DB spellings are dropped, and the run reports success. Docker/MySQL/git seams
# are stubbed in subshells; assertions run in the parent shell so the runner counts them.

_cr_tmp="$(mktemp -d)"
_cr_main="$_cr_tmp/main"
mkdir -p "$_cr_main"
printf 'DB_DATABASE=myapp\n' > "$_cr_main/.env"
printf 'DB_CONNECTION=mysql\nTEST_DB_DATABASE=testing\nDB_DATABASE="${TEST_DB_DATABASE}"\n' > "$_cr_main/.env.testing"

# A branch whose slug exceeds the fitted-name budget, so the fitted and legacy test DB names differ.
_cr_branch='feature/really-long-branch-name-that-exceeds-the-fitting-limit'
_cr_slug="$(swt_slugify "$_cr_branch")"
_cr_db="$(swt_db_name myapp "$_cr_slug" "$_cr_branch")"
_cr_testdb="$(swt_test_db_name testing "$_cr_slug" "$_cr_branch")"
_cr_legacy_testdb="testing_${_cr_slug}"
assert_eq no "$([[ "$_cr_testdb" == "$_cr_legacy_testdb" ]] && echo yes || echo no)" \
  "fixture branch makes the fitted test DB name differ from the legacy one"

_cr_log="$_cr_tmp/calls.log"

_cr_cleanup_run() { # -> runs cmd_cleanup for the vanished worktree, recording seam calls
  : > "$_cr_log"
  (
    SWT_MAIN_DIR="$_cr_main"
    SWT_WORKTREE_DIR="$_cr_tmp/trees"
    docker()      { printf 'DOCKER:%s\n' "$*" >> "$_cr_log"; }
    db_drop()     { printf 'DROP:%s\n' "$1" >> "$_cr_log"; }
    db_exec_sql() { printf 'SQL:%s\n' "$1" >> "$_cr_log"; }
    git()         { printf 'GIT:%s\n' "$*" >> "$_cr_log"; case "$*" in *'worktree remove'*) return 1;; esac; return 0; }
    "$@"
  ) 2>&1
}

# --- (a) recompute path: container + runtime DB + both test DB spellings, exit 0 ---
_cr_rc=0
_cr_out="$(_cr_cleanup_run cmd_cleanup --force "$_cr_branch")" || _cr_rc=$?
_cr_calls="$(cat "$_cr_log")"
assert_eq 0 "$_cr_rc"                                              "cleanup of a vanished worktree exits 0"
assert_contains "$_cr_out" "no worktree registered for $_cr_branch" "cleanup does not claim it cleaned up a registered worktree"
assert_contains "$_cr_out" "recomputed names: $_cr_db, $_cr_testdb" "cleanup names the databases it recomputed"
assert_contains "$_cr_calls" "DOCKER:rm -f ${_cr_slug}-laravel.test-1" "removes the container by recomputed name"
assert_contains "$_cr_calls" "DROP:$_cr_db"                        "drops the recomputed runtime DB"
assert_contains "$_cr_calls" "DROP:$_cr_testdb"                    "drops the recomputed fitted test DB"
assert_contains "$_cr_calls" "DROP:$_cr_legacy_testdb"             "drops the legacy unfitted test DB"
assert_contains "$_cr_calls" "GIT:-C $_cr_main worktree prune"     "prunes the stale git-worktree registration"
assert_contains "$_cr_calls" "SQL:SELECT SCHEMA_NAME FROM information_schema.SCHEMATA WHERE SCHEMA_NAME LIKE '${_cr_testdb}\\_test\\_%';" \
  "looks for the fitted test DB's parallel children"

# --- no duplicate drop when the fitted and legacy test names coincide ---
_cr_short_branch='shortbr'
_cr_out="$(_cr_cleanup_run cmd_cleanup --force "$_cr_short_branch")"
assert_eq 1 "$(grep -c '^DROP:testing_shortbr$' "$_cr_log")" "identical fitted/legacy test names are dropped once"

# --- (b) guards hold in the recompute path ---
_cr_guarded_run() {
  : > "$_cr_log"
  (
    SWT_MAIN_DIR="$_cr_main"
    SWT_WORKTREE_DIR="$_cr_tmp/trees"
    swt_db_name()      { printf 'myapp'; }
    swt_test_db_name() { printf 'testing'; }
    docker()      { printf 'DOCKER:%s\n' "$*" >> "$_cr_log"; }
    db_drop()     { printf 'DROP:%s\n' "$1" >> "$_cr_log"; }
    db_exec_sql() { printf 'SQL:%s\n' "$1" >> "$_cr_log"; }
    git()         { case "$*" in *'worktree remove'*) return 1;; esac; return 0; }
    cmd_cleanup --force "$_cr_branch"
  ) 2>&1
}
_cr_out="$(_cr_guarded_run)"
_cr_calls="$(cat "$_cr_log")"
assert_contains "$_cr_out" "matches the main database"      "recomputed runtime DB equal to main's is refused"
assert_contains "$_cr_out" "matches the main test database" "recomputed test DB equal to main's is refused"
assert_eq 0 "$(grep -c '^DROP:myapp$' "$_cr_log")"          "main's runtime DB is never dropped"
assert_eq 0 "$(grep -c '^DROP:testing$' "$_cr_log")"        "main's test DB is never dropped"
assert_contains "$_cr_calls" "DROP:testing_${_cr_slug}"     "the worktree's own legacy test DB is still dropped"

# --- (c) removed==0 with a missing directory is success on its own ---
_cr_rc=0
_cr_out="$(
  SWT_MAIN_DIR="$_cr_main"
  SWT_WORKTREE_DIR="$_cr_tmp/trees"
  _teardown_infra() { :; }
  git() { case "$*" in *'worktree remove'*) return 1;; esac; return 0; }
  cmd_cleanup --force "$_cr_branch"
)" || _cr_rc=$?
assert_eq 0 "$_cr_rc"                                              "removed==0 with a missing directory exits 0"
assert_contains "$_cr_out" "no worktree registered for $_cr_branch" "removed==0 with a missing directory reports what it did"

# --- (d) the derived path belongs to another (live/registered) worktree: refuse ---
_cr_live="$_cr_tmp/trees/$_cr_slug"
mkdir -p "$_cr_live"
_cr_rc=0
_cr_out="$( (
  SWT_MAIN_DIR="$_cr_main"
  SWT_WORKTREE_DIR="$_cr_tmp/trees"
  _dir_is_live_worktree() { [[ "$1" == "$_cr_live" ]]; }
  _teardown_infra() { echo 'TORE-DOWN'; }
  git() { return 0; }
  cmd_cleanup --force "$_cr_branch"
) 2>&1 )" || _cr_rc=$?
assert_eq 1 "$_cr_rc"                                    "a live worktree at the derived path is refused"
assert_contains "$_cr_out" "belongs to another branch"   "the refusal names the conflict"
case "$_cr_out" in *TORE-DOWN*) assert_eq no yes "a live sibling worktree must not be torn down" ;;
  *) assert_eq ok ok "a live sibling worktree is left alone" ;; esac

_cr_rc=0
_cr_out="$( (
  SWT_MAIN_DIR="$_cr_main"
  SWT_WORKTREE_DIR="$_cr_tmp/trees"
  _dir_is_live_worktree() { return 1; }
  list_worktree_paths() { printf '%s\n' "$_cr_live"; }
  _teardown_infra() { echo 'TORE-DOWN'; }
  git() { return 0; }
  cmd_cleanup --force "$_cr_branch"
) 2>&1 )" || _cr_rc=$?
assert_eq 1 "$_cr_rc"                                    "a registered path at the derived location is refused"
assert_contains "$_cr_out" "belongs to another branch"   "the registered-path refusal names the conflict"
rmdir "$_cr_live"

# --- (e) --delete-branch is refused when no worktree was registered ---
_cr_rc=0
: > "$_cr_log"
_cr_out="$( (
  SWT_MAIN_DIR="$_cr_main"
  SWT_WORKTREE_DIR="$_cr_tmp/trees"
  _teardown_infra() { :; }
  git() { printf 'GIT:%s\n' "$*" >> "$_cr_log"; case "$*" in *'worktree remove'*) return 1;; esac; return 0; }
  cmd_cleanup --force --delete-branch "$_cr_branch"
) 2>&1 )" || _cr_rc=$?
assert_eq 0 "$_cr_rc"                                     "the fallback path still exits 0 with --delete-branch"
assert_contains "$_cr_out" "not touching the branch"      "--delete-branch is refused in the fallback path"
assert_eq 0 "$(grep -c 'GIT:.*branch -D' "$_cr_log")"     "the branch is never deleted in the fallback path"

# --- forensic labels: the worktree's DB names ride along on the container ---
_cr_labels="$(SWT_APP_DB=myapp_wt SWT_APP_TEST_DB=testing_wt render_override sail net laravel.test mysql)"
assert_contains "$_cr_labels" "    labels:"                                "render_override opens a labels block"
assert_contains "$_cr_labels" "sail-worktree.db_database=myapp_wt"         "render_override labels the runtime DB"
assert_contains "$_cr_labels" "sail-worktree.test_db_database=testing_wt"  "render_override labels the test DB"
case "$(render_override sail net laravel.test mysql)" in
  *labels:*) assert_eq no yes "plain render must not emit a labels block" ;;
  *)         assert_eq ok ok  "plain render has no labels block" ;;
esac
_cr_ntlabels="$(SWT_APP_DB=myapp_wt render_traefik_override sail net laravel.test proxy proxy \
                  h.localhost reverb.h.localhost h-localhost 8080 mysql)"
assert_contains "$_cr_ntlabels" "sail-worktree.db_database=myapp_wt" "traefik override labels the runtime DB"

rm -rf "$_cr_tmp"
