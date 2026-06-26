# Default: sibling "<project>-trees/<slug>" next to the main checkout.
tmp="$(mktemp -d)"; mreal="$(cd "$tmp" && pwd -P)"
out="$(SWT_MAIN_DIR="$tmp" worktree_dir feature_x)"
assert_eq "$(dirname "$mreal")/$(basename "$mreal")-trees/feature_x" "$out" "default sibling worktree dir"
rm -rf "$tmp"

# Override via SWT_WORKTREE_DIR (does not consult main_checkout_dir, so a fake SWT_MAIN_DIR is fine)
out="$(SWT_WORKTREE_DIR=/tmp/wts SWT_MAIN_DIR=/home/u/htdocs/myapp worktree_dir feature_x)"
assert_eq "/tmp/wts/feature_x" "$out" "SWT_WORKTREE_DIR override"
