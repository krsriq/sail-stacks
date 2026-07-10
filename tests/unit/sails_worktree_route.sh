# Worktree passthrough, two tiers: worktree-ONLY subcommands (create/cleanup/prune/dev/
# teardown/ports) forward to sail-worktree from ANY cwd; overlapping ones (up/down/adopt)
# forward only inside a linked worktree. sails-global commands never forward.

# --- predicate sets (pure, no git/docker) ---
for c in create cleanup prune dev teardown ports; do
  assert_status 0 _sails_worktree_only "$c"
done
for c in up down adopt list proxy poweroff release bogus; do
  assert_status 1 _sails_worktree_only "$c"
done
for c in up down adopt dev ports teardown cleanup create prune; do
  assert_status 0 _sails_worktree_routed "$c"
done
for c in list proxy poweroff release bogus; do
  assert_status 1 _sails_worktree_routed "$c"
done

# --- worktree detection + real forwarding (hermetic temp repos; no docker) ---
if command -v git >/dev/null 2>&1; then
  _mk_repo() { # -> prints "$tmp"; creates $tmp/r (main) + $tmp/w (linked worktree on branch b)
    local tmp; tmp="$(mktemp -d)"
    (
      cd "$tmp" && git init -q r && cd r \
        && git config user.email t@t && git config user.name t \
        && git -c commit.gpgsign=false commit -q --allow-empty -m init \
        && git worktree add -q ../w -b b
    ) >/dev/null 2>&1
    printf '%s' "$tmp"
  }

  tmp="$(_mk_repo)"

  ( cd "$tmp/r" && _sails_in_worktree ); rc=$?
  assert_eq 1 "$rc" "main checkout is NOT a linked worktree"
  ( cd "$tmp/w" && _sails_in_worktree ); rc=$?
  assert_eq 0 "$rc" "linked worktree is detected"

  # Stub stands in for sail-worktree: echoes the args it was exec'd with.
  stub="$tmp/stub"
  printf '#!/usr/bin/env bash\necho "STUB $*"\n' > "$stub"; chmod +x "$stub"

  out="$( cd "$tmp/w" && SAILS_WORKTREE_BIN="$stub" bash "$SAILS_ROOT_DIR/bin/sails" dev myarg 2>&1 )"
  assert_contains "$out" "STUB dev myarg" "sails dev in a worktree forwards to sail-worktree"

  out="$( cd "$tmp/w" && SAILS_WORKTREE_BIN="$stub" bash "$SAILS_ROOT_DIR/bin/sails" up 2>&1 )"
  assert_contains "$out" "STUB up" "sails up in a worktree forwards (overlapping name)"

  # A sails-global command is NOT forwarded even inside a worktree — the stub stays silent.
  out="$( cd "$tmp/w" && SAILS_WORKTREE_BIN="$stub" bash "$SAILS_ROOT_DIR/bin/sails" --help 2>&1 )"
  assert_contains "$out" "sails up [dir]" "sails --help in a worktree stays sails (not forwarded)"

  # Worktree-only commands forward from the MAIN checkout too (one command surface).
  out="$( cd "$tmp/r" && SAILS_WORKTREE_BIN="$stub" bash "$SAILS_ROOT_DIR/bin/sails" dev 2>&1 )"
  assert_contains "$out" "STUB dev" "dev in the main checkout forwards to sail-worktree"
  out="$( cd "$tmp/r" && SAILS_WORKTREE_BIN="$stub" bash "$SAILS_ROOT_DIR/bin/sails" create feat-x 2>&1 )"
  assert_contains "$out" "STUB create feat-x" "create in the main checkout forwards with args"

  # Overlapping commands do NOT forward from the main checkout — `up` stays sails's own
  # (it fails on the compose-less temp repo rather than echoing via the stub).
  out="$( cd "$tmp/r" && SAILS_WORKTREE_BIN="$stub" bash "$SAILS_ROOT_DIR/bin/sails" up 2>&1 )"; rc=$?
  case "$out" in *"STUB up"*) assert_eq no yes "up in the main checkout must not forward" ;;
    *) assert_eq ok ok "up in the main checkout stays sails" ;; esac

  # `sails worktree <anything...>` (alias wt) forwards VERBATIM from anywhere — including the
  # overlapping names the flat tiers reserve for sails in a main checkout.
  out="$( cd "$tmp/r" && SAILS_WORKTREE_BIN="$stub" bash "$SAILS_ROOT_DIR/bin/sails" worktree up feat-x 2>&1 )"
  assert_contains "$out" "STUB up feat-x" "worktree namespace forwards overlapping cmd from main checkout"
  out="$( cd "$tmp/r" && SAILS_WORKTREE_BIN="$stub" bash "$SAILS_ROOT_DIR/bin/sails" wt list 2>&1 )"
  assert_contains "$out" "STUB list" "wt alias forwards verbatim"
  out="$( cd "$tmp/r" && SAILS_WORKTREE_BIN="$tmp/nope" bash "$SAILS_ROOT_DIR/bin/sails" worktree up 2>&1 )"
  assert_contains "$out" "isn't at" "missing backend reported for worktree namespace"

  # Missing sail-worktree binary is reported clearly rather than silently falling through.
  out="$( cd "$tmp/w" && SAILS_WORKTREE_BIN="$tmp/nope" bash "$SAILS_ROOT_DIR/bin/sails" dev 2>&1 )"; rc=$?
  assert_contains "$out" "sail-worktree isn't at" "missing sail-worktree bin is reported"

  rm -rf "$tmp"
  unset -f _mk_repo
else
  skip_test "git not available — worktree detection/forwarding tests skipped"
fi
