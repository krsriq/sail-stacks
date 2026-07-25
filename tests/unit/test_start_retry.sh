# start_worktree_app renders the override right before booting, so a leftover container that
# pins a dead network id (main recreated since) or a stale bind mount defeats a plain `up -d`
# — its config hash is unchanged, so compose starts the stale record and fails. The boot must
# retry with --force-recreate to heal it. Stubs live inside command-substitution subshells so
# they don't leak to sibling tests; assertions run in the parent shell so a failure counts.
# dc_wt's real signature is `dc_wt DIR ARGS...`, so each stub shifts off the worktree dir.

# Plain `up` fails (simulating the stale-network start error); the --force-recreate retry heals.
heal="$(
  _wait_app_ready() { :; }
  dc_wt() { shift; echo "dc: $*"; [[ "$*" == *--force-recreate* ]] && return 0; return 1; }
  start_worktree_app /tmp/swt-none br laravel.test 0 1 2>&1 && echo "RET=0" || echo "RET=$?"
)"
assert_contains "$heal" "dc: up -d --no-deps laravel.test"                "plain up attempted first"
assert_contains "$heal" "dc: up -d --no-deps --force-recreate laravel.test" "retry force-recreates on failure"
assert_contains "$heal" "recreating"                                       "retry announces the recreate"
assert_contains "$heal" "RET=0"                                            "boot succeeds via the retry"
assert_eq 2 "$(printf '%s\n' "$heal" | grep -c '^dc: ')"                   "exactly two boot attempts"

# Happy path: a clean `up` succeeds, so no force-recreate and no second attempt.
clean="$(
  _wait_app_ready() { :; }
  dc_wt() { shift; echo "dc: $*"; return 0; }
  start_worktree_app /tmp/swt-none br laravel.test 0 1 2>&1
)"
assert_contains "$clean" "dc: up -d --no-deps laravel.test"                "clean boot attempts plain up"
assert_eq 1 "$(printf '%s\n' "$clean" | grep -c '^dc: ')"                  "clean boot makes a single attempt"
case "$clean" in
  *--force-recreate*) _swt_report fail "clean boot must not force-recreate" ;;
  *)                  _swt_report ok   "clean boot does not force-recreate" ;;
esac
