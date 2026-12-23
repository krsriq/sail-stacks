# cleanup in a real throwaway repo: every refusal leaves folder, container and databases alone,
# and leftovers are reported without ever listing a live database. Docker/MySQL are stubbed.

_sc_tmp="$(cd "$(mktemp -d)" && pwd -P)"
_sc_main="$_sc_tmp/main dir"   # a space on purpose
_sc_log="$_sc_tmp/calls.log"
mkdir -p "$_sc_main"
git init -q -b main "$_sc_main"
git -C "$_sc_main" config user.email t@example.com
git -C "$_sc_main" config user.name t
printf '.env*\n' > "$_sc_main/.gitignore"
git -C "$_sc_main" add .gitignore
git -C "$_sc_main" commit -qm init
printf 'DB_DATABASE=myapp\n' > "$_sc_main/.env"

_sc_worktree() { # BRANCH SLUG
  git -C "$_sc_main" worktree add -q -b "$1" "$_sc_tmp/$2"
  printf 'COMPOSE_PROJECT_NAME=%s\nDB_DATABASE=myapp_%s\n' "$2" "$2" > "$_sc_tmp/$2/.env"
}

_SC_MYSQL=0
_SC_DBS=''
_SC_PS=''
_sc_run() { # CMD ARGS... -> combined output; seam calls go to $_sc_log
  : > "$_sc_log"
  (
    cd "$_sc_main"
    export SAILS_ROOTS="$_sc_tmp/none"
    docker()        { printf 'DOCKER:%s\n' "$*" >> "$_sc_log"; }
    _docker_wt_ps() { printf '%s' "$_SC_PS"; }
    dc_wt()         { printf 'DCWT:%s\n' "$*" >> "$_sc_log"; }
    db_drop()       { printf 'DROP:%s\n' "$1" >> "$_sc_log"; }
    db_exec_sql()   { [[ "$_SC_MYSQL" == 0 ]] || return 1; case "$1" in *SCHEMATA*) printf '%s' "$_SC_DBS";; esac; }
    "$@"
  ) 2>&1
}

_sc_untouched() { # SLUG LABEL
  assert_eq yes "$([[ -d "$_sc_tmp/$1" ]] && echo yes || echo no)" "$2: the folder stays"
  assert_eq ''  "$(cat "$_sc_log")"                                "$2: no container or database is touched"
}

# --- in use by a session ---
_sc_worktree wt-locked wt_locked
git -C "$_sc_main" worktree lock --reason 'claude session x' "$_sc_tmp/wt_locked"
for _sc_flag in '' --force; do
  _sc_rc=0; _sc_out="$(_sc_run cmd_cleanup wt-locked $_sc_flag)" || _sc_rc=$?
  assert_eq 1 "$_sc_rc"                                     "a locked worktree is refused ${_sc_flag:-without --force}"
  assert_contains "$_sc_out" 'claude session x'             "the refusal names the lock reason"
  _sc_untouched wt_locked "locked ${_sc_flag}"
done
case "$_sc_out" in *unlock*) assert_eq no yes "the refusal must not suggest unlocking" ;;
  *) assert_eq ok ok "the refusal does not suggest unlocking" ;; esac
_sc_rc=0; _sc_out="$(_sc_run cmd_teardown wt-locked)" || _sc_rc=$?
assert_eq 1 "$_sc_rc"                                       "teardown of someone else's locked worktree is refused"
_sc_untouched wt_locked "teardown locked"
_sc_own_teardown() { cd "$_sc_tmp/wt_locked"; cmd_teardown; }
_sc_rc=0; _sc_out="$(_sc_run _sc_own_teardown)" || _sc_rc=$?
assert_eq 0 "$_sc_rc"                                       "teardown inside your own locked worktree works"

# --- the main checkout is never a worktree ---
for _sc_flag in '' --force; do
  _sc_rc=0; _sc_out="$(_sc_run cmd_cleanup main $_sc_flag)" || _sc_rc=$?
  assert_eq 1 "$_sc_rc"                                     "the main checkout's branch is refused ${_sc_flag:-without --force}"
  assert_eq yes "$([[ -f "$_sc_main/.env" && -d "$_sc_main/.git" ]] && echo yes || echo no)" "the main checkout survives"
  assert_eq '' "$(cat "$_sc_log")"                          "main's container and databases are not touched"
done

# --- MySQL down ---
_sc_worktree wt-down wt_down
_SC_MYSQL=1
_sc_rc=0; _sc_out="$(_sc_run cmd_cleanup wt-down)" || _sc_rc=$?
assert_eq 1 "$_sc_rc"                                       "cleanup stops when MySQL is down"
assert_contains "$_sc_out" 'Nothing was removed'            "it says nothing was removed"
_sc_untouched wt_down "MySQL down"
_sc_worktree wt-sqlite wt_sqlite
printf 'DB_CONNECTION=sqlite\n' > "$_sc_main/.env"
_sc_rc=0; _sc_out="$(_sc_run cmd_cleanup wt-sqlite)" || _sc_rc=$?
assert_eq 0 "$_sc_rc"                                       "a project without a MySQL database can still clean up"
printf 'DB_DATABASE=myapp\n' > "$_sc_main/.env"
_SC_MYSQL=0

# --- uncommitted changes, wrong branch ---
echo x > "$_sc_tmp/wt_down/new-file"
_sc_rc=0; _sc_out="$(_sc_run cmd_cleanup wt-down)" || _sc_rc=$?
assert_eq 1 "$_sc_rc"                                       "uncommitted changes are refused"
_sc_untouched wt_down "dirty"
rm "$_sc_tmp/wt_down/new-file"
_sc_rc=0; _sc_out="$(_sc_run cmd_cleanup down)" || _sc_rc=$?
assert_eq 1 "$_sc_rc"                                       "an unknown branch is not reported as success"
assert_contains "$_sc_out" '  wt-down'                      "it lists the worktree branches"
_sc_untouched wt_down "unknown branch"

# --- adopt's generated file does not make the worktree dirty ---
git_exclude "$_sc_tmp/wt_down" '/compose.sail-worktree.yaml'
printf 'services: {}\n' > "$_sc_tmp/wt_down/compose.sail-worktree.yaml"
assert_eq '' "$(git -C "$_sc_tmp/wt_down" status --porcelain)" "the generated override leaves git status clean"

# --- success: merged branch goes, unmerged branch stays ---
_sc_rc=0; _sc_out="$(_sc_run cmd_cleanup wt-down)" || _sc_rc=$?
assert_eq 0 "$_sc_rc"                                       "a clean worktree is removed"
assert_eq no "$([[ -d "$_sc_tmp/wt_down" ]] && echo yes || echo no)" "its folder is gone"
assert_contains "$(cat "$_sc_log")" 'DROP:myapp_wt_down'    "its database is dropped"
assert_eq '' "$(git -C "$_sc_main" branch --list wt-down)"  "its merged branch is deleted"
_sc_worktree wt-open wt_open
git -C "$_sc_tmp/wt_open" commit -q --allow-empty -m work
_sc_out="$(_sc_run cmd_cleanup wt-open)"
assert_contains "$_sc_out" 'wt-open kept'                   "an unmerged branch is reported as kept"
assert_contains "$(git -C "$_sc_main" branch --list wt-open)" 'wt-open' "an unmerged branch is kept"

git -C "$_sc_main" update-ref refs/remotes/origin/wt-open wt-open
git -C "$_sc_main" config branch.wt-open.remote origin
git -C "$_sc_main" config branch.wt-open.merge refs/heads/wt-open
git -C "$_sc_main" config remote.origin.url x
git -C "$_sc_main" config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'
_delete_branch_if_merged "$_sc_main" wt-open >/dev/null
assert_contains "$(git -C "$_sc_main" branch --list wt-open)" 'wt-open' "a pushed but unmerged branch is kept"

# --- a lock whose folder is gone does not block the recovery ---
_sc_worktree wt-stale wt_stale
git -C "$_sc_main" worktree lock "$_sc_tmp/wt_stale"
mv "$_sc_tmp/wt_stale" "$_sc_tmp/moved"
_sc_rc=0; _sc_out="$(_sc_run cmd_cleanup --force wt-stale)" || _sc_rc=$?
assert_eq 0 "$_sc_rc"                                       "cleanup --force recovers a locked worktree whose folder is gone"

# --- live databases are never leftovers ---
_sc_worktree wt-live wt_live
printf 'DB_DATABASE=myapp\n' > "$_sc_tmp/wt_live/.env"      # as in the middle of an adopt
_sc_worktree wt-suite wt_suite
printf 'DB_DATABASE=myapp_wt_suite\nSWT_TEST_DB_DATABASE=myapp_testing_wt_suite\n' > "$_sc_tmp/wt_suite/.env"
_SC_DBS=$'myapp_wt_live\nmyapp_wt_suite\nmyapp_testing_wt_suite_test_3\nmyapp_dead\nmyapp_dead_test_1\n'
_sc_out="$(_sc_run _orphan_dbs myapp)"
assert_eq $'myapp_dead\nmyapp_dead_test_1' "$_sc_out"       "only databases nothing uses are leftovers"
_sc_dbs="$_SC_DBS"; _SC_DBS=$'myapp_testing\nmyapp_testing_wt_live\nmyapp_dead\n'
printf 'DB_DATABASE=myapp_testing\n' > "$_sc_main/.env.testing"
assert_eq myapp_dead "$(_sc_run _orphan_dbs myapp myapp_testing)" "the test database of a worktree in mid-adopt is in use"
_SC_DBS="$_sc_dbs"
mkdir -p "$_sc_tmp/htdocs/a" "$_sc_tmp/htdocs/b"
printf 'DB_DATABASE=myapp_testing\n' | tee "$_sc_main/.env.testing" > "$_sc_tmp/htdocs/a/.env.testing"
for _sc_p in a b; do : > "$_sc_tmp/htdocs/$_sc_p/compose.sails.yaml"; printf 'DB_DATABASE=myapp_%s\n' "$_sc_p" > "$_sc_tmp/htdocs/$_sc_p/.env"; done
_sc_neighbours() { unset SAILS_ROOTS; HOME="$_sc_tmp"; _orphan_dbs myapp myapp_testing; }
_sc_dbs="$_SC_DBS"; _SC_DBS=$'myapp_testing\nmyapp_testing_test_1\nmyapp_a\nmyapp_b\nmyapp_dead\n'
assert_eq myapp_dead "$(_sc_run _sc_neighbours)"            "main's test database and neighbouring projects are in use"
_SC_DBS="$_sc_dbs"; rm "$_sc_main/.env.testing"
_sc_broken_in_use() { _dbs_in_use() { return 1; }; _orphan_dbs myapp; }
_sc_rc=0; _sc_out="$(_sc_run _sc_broken_in_use)" || _sc_rc=$?
assert_eq '1:' "$_sc_rc:$_sc_out"                           "nothing is listed when the used databases are unknown"

# --- report: exact command, silent when empty or MySQL is down ---
_sc_out="$(_sc_run report_leftovers)"
assert_contains "$_sc_out" 'sails prune --force myapp_dead myapp_dead_test_1' "the report prints the exact command"
_SC_MYSQL=1; assert_eq '' "$(_sc_run report_leftovers)"     "no report while MySQL is down"; _SC_MYSQL=0
_sc_dbs="$_SC_DBS"; _SC_DBS=''; assert_eq '' "$(_sc_run report_leftovers)" "no report without leftovers"; _SC_DBS="$_sc_dbs"

# --- prune --force NAME deletes only what was approved and is still a leftover ---
_sc_out="$(_sc_run cmd_prune --force myapp_dead myapp_wt_live)"
assert_eq 'DROP:myapp_dead' "$(grep DROP "$_sc_log")"       "only the named leftover is dropped"
assert_contains "$_sc_out" 'myapp_wt_live is not a leftover' "a named live database is refused"
_SC_PS="$(printf 'old-laravel.test-1\t%s\tcompose.yaml,compose.sail-worktree.yaml' "$_sc_tmp/old")"$'\n'
_sc_out="$(_sc_run cmd_prune --force myapp_dead)"
assert_eq '' "$(grep 'DOCKER:rm' "$_sc_log")"               "a leftover container that was not named stays"
_sc_out="$(_sc_run cmd_prune)"
assert_contains "$_sc_out" 'sails prune --force old-laravel.test-1 myapp_dead myapp_dead_test_1' "the dry run names what it would delete"
_SC_PS=''
_sc_out="$(_sc_run cmd_prune myapp_dead)"
assert_eq '' "$(cat "$_sc_log")"                            "a name without --force deletes nothing"

# --- main(): report after the command, exit codes untouched ---
_sc_main_ok()   { cmd_cleanup() { echo CLEANED; }; main cleanup x; }
_sc_main_keep() { cmd_cleanup() { echo CLEANED; }; main cleanup x --keep-db; }
_sc_main_boom() { cmd_cleanup() { echo CLEANED; }; report_leftovers() { false; exit 9; }; main cleanup x; }
_sc_main_gone() { cmd_cleanup() { git -C "$_sc_main" worktree remove --force "$_sc_tmp/wt_cwd"; }; cd "$_sc_tmp/wt_cwd"; main cleanup x; }
_sc_main_other() { cmd_adopt() { :; }; cmd_create() { :; }; cmd_teardown() { :; }; main "$1"; }
assert_contains "$(_sc_run _sc_main_ok)"   'myapp_dead'     "cleanup reports leftovers"
# A child process, because errexit is off inside `||`.
_sc_rc=0
( cd "$_sc_main" && bash -c 'source "$1"; cmd_cleanup() { return 3; }; report_leftovers() { :; }; main cleanup x' _ "$root/bin/sail-worktree" ) || _sc_rc=$?
assert_eq 3 "$_sc_rc"                                       "a failed command keeps its exit code"
assert_eq CLEANED "$(_sc_run _sc_main_keep)"                "--keep-db is not followed by an offer to delete"
_sc_rc=0; _sc_run _sc_main_boom >/dev/null || _sc_rc=$?
assert_eq 0 "$_sc_rc"                                       "a broken report does not fail the command"
assert_contains "$(_sc_run _sc_main_other adopt)"  'myapp_dead' "adopt reports leftovers"
assert_contains "$(_sc_run _sc_main_other create)" 'myapp_dead' "create reports leftovers"
assert_eq '' "$(_sc_run _sc_main_other teardown)"           "teardown does not"
_sc_worktree wt-cwd wt_cwd
assert_contains "$(_sc_run _sc_main_gone)" 'myapp_dead'     "the report works after cleanup removed the current folder"

rm -rf "$_sc_tmp"
