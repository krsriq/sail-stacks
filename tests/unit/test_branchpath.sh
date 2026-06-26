tmp="$(mktemp -d)"
( cd "$tmp" && git init -q && git -c user.email=t@t -c user.name=t commit -q --allow-empty -m init )
( cd "$tmp" && git worktree add -q "$tmp/wt-feat" -b feat >/dev/null 2>&1 )
out="$(cd "$tmp" && find_worktree_for_branch feat)"
assert_eq "$(cd "$tmp/wt-feat" && pwd -P)" "$(cd "$out" && pwd -P)" "resolve branch -> worktree path"
assert_status 1 bash -c "cd '$tmp'; source '$root/bin/sail-worktree'; find_worktree_for_branch nope"
rm -rf "$tmp"
