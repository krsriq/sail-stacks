# `sails list` nests each project's `sail-worktree list` beneath it. sails_print_worktrees
# reuses the real worktree CLI (stubbed here), dropping the redundant header/(main) rows and
# indenting the rest. Stubs live INSIDE the command-substitution subshells so they don't leak
# to sibling test files (see sails_discovery.sh for the isolation rationale).

wd="$(mktemp -d)"
mkdir -p "$wd/gru-hub"

# Fake sail-worktree: emits a header, a (main) row, and one worktree row — like the real `list`.
cat > "$wd/fake-swt" <<'EOF'
#!/usr/bin/env bash
[[ "$1" == list ]] || exit 0
printf 'BRANCH DIR APP_PORT DB STATUS URL\n'
printf '%s %s - gru_hub - http://gru-hub.localhost\n' '(main)' "$SWT_MAIN_DIR"
printf 'feature-x %s-trees/feature-x 8123 gru_hub_feat running http://feature-x.gru-hub.localhost\n' "$SWT_MAIN_DIR"
EOF
chmod +x "$wd/fake-swt"

nested="$(
  SAILS_WORKTREE_BIN="$wd/fake-swt"
  git() { return 0; }                       # precheck: treat dir as a git worktree
  sails_print_worktrees "$wd/gru-hub" '    '
)"
assert_contains "$nested" "worktrees:"                         "nest: sub-header printed"
assert_contains "$nested" "feature-x"                          "nest: worktree row shown"
assert_contains "$nested" "    BRANCH"                          "nest: header indented"
assert_contains "$nested" "http://feature-x.gru-hub.localhost" "nest: worktree URL carried through"
# The redundant "(main)" row is dropped (the sails project row already represents main).
if [[ "$nested" == *"(main)"* ]]; then _swt_report fail "nest: (main) row dropped"
else _swt_report ok "nest: (main) row dropped"; fi

# No worktrees (only header + main) -> completely silent.
cat > "$wd/fake-swt-empty" <<'EOF'
#!/usr/bin/env bash
[[ "$1" == list ]] || exit 0
printf 'BRANCH DIR APP_PORT DB STATUS URL\n'
printf '%s %s - gru_hub - http://gru-hub.localhost\n' '(main)' "$SWT_MAIN_DIR"
EOF
chmod +x "$wd/fake-swt-empty"
empty="$(
  SAILS_WORKTREE_BIN="$wd/fake-swt-empty"
  git() { return 0; }
  sails_print_worktrees "$wd/gru-hub" '    '
)"
assert_eq "" "$empty"                                          "no worktrees -> silent"

# Non-git dir (precheck fails) -> silent, no error.
nongit="$(
  SAILS_WORKTREE_BIN="$wd/fake-swt"
  git() { return 1; }
  sails_print_worktrees "$wd/gru-hub" '    '
)"
assert_eq "" "$nongit"                                         "non-git dir -> silent"

# Missing worktree binary -> silent, no error.
missing="$(
  SAILS_WORKTREE_BIN="$wd/does-not-exist"
  git() { return 0; }
  sails_print_worktrees "$wd/gru-hub" '    '
)"
assert_eq "" "$missing"                                        "missing swt bin -> silent"

rm -rf "$wd"
