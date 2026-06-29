# resolve_wt_branch: branch arg vs. current-worktree fallback, with guards.

_rwb_repo() { # -> prints main checkout dir of a fresh repo with one worktree
  local parent main
  parent="$(mktemp -d)"
  main="$parent/main"
  ( git init -q "$main" \
      && cd "$main" \
      && git -c user.email=t@t -c user.name=t commit -q --allow-empty -m init \
      && git worktree add -q -b feature "$parent/wt-feature" >/dev/null 2>&1 )
  printf '%s' "$main"
}

main="$(_rwb_repo)"
parent="$(dirname "$main")"
wt="$(cd "$parent/wt-feature" && pwd -P)"

# 1) Explicit branch resolves to its worktree, from anywhere (cwd = main).
out="$( cd "$main" && resolve_wt_branch up feature )"
assert_eq "$wt"$'\t'"feature" "$out" "explicit branch -> worktree path + branch"

# 2) Bare invocation inside the worktree falls back to that worktree's branch.
out="$( cd "$wt" && resolve_wt_branch up )"
assert_eq "$wt"$'\t'"feature" "$out" "bare from worktree -> current worktree"

# 3) Unknown branch fails.
assert_status 1 env SWT_MAIN_DIR="$main" bash -c "source '$root/bin/sail-worktree'; resolve_wt_branch up nope"

# 4) Bare invocation from the main checkout is refused (not a worktree to act on).
err="$( cd "$main" && resolve_wt_branch up 2>&1 1>/dev/null || true )"
assert_contains "$err" "main checkout" "bare from main checkout is refused"

# 5) Detached HEAD with no arg is refused.
( cd "$wt" && git checkout -q --detach >/dev/null 2>&1 )
err="$( cd "$wt" && resolve_wt_branch up 2>&1 1>/dev/null || true )"
assert_contains "$err" "detached HEAD" "detached HEAD with no arg is refused"

rm -rf "$parent"
