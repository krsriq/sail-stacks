# `sails install-hooks` writes/merges the guard hook into .claude/settings.json.
# Pure filesystem — no Docker. Assertions run in the PARENT shell (an assert inside a
# ( ) subshell increments SWT_TESTS_FAIL only there, so the runner would report green).

_ih_root="$(mktemp -d)"
mkdir -p "$_ih_root/fresh"

# Fresh project: no .claude at all.
out="$(cmd_install_hooks "$_ih_root/fresh")"
settings="$_ih_root/fresh/.claude/settings.json"
[[ -f "$settings" ]] \
  && _swt_report ok "fresh install creates .claude/settings.json" \
  || _swt_report fail "fresh install creates .claude/settings.json"
assert_contains "$out" "wrote $settings"                  "reports the file it wrote"
content="$(cat "$settings")"
assert_contains "$content" '"PreToolUse"'                 "PreToolUse section written"
assert_contains "$content" '"ExitWorktree"'               "ExitWorktree matcher written"
assert_contains "$content" '"PostToolUse"'                "PostToolUse section written"
assert_contains "$content" '"EnterWorktree"'              "EnterWorktree matcher written"
assert_contains "$content" 'hooks/sail-worktree-guard.sh' "points at the bundled guard"
assert_contains "$content" '"type": "command"'            "hook entry is a command hook"

if command -v jq >/dev/null 2>&1; then
  assert_status 0 jq -e . "$settings"
  assert_eq 1 "$(jq '.hooks.PreToolUse | length' "$settings")"  "one PreToolUse entry"
  assert_eq 1 "$(jq '.hooks.PostToolUse | length' "$settings")" "one PostToolUse entry"
else
  skip_test "jq-backed JSON assertions (jq absent)"
fi

# Second run is a no-op — same bytes, no duplicated entry.
before="$(cat "$settings")"
out2="$(cmd_install_hooks "$_ih_root/fresh")"
assert_contains "$out2" "already installed"               "second run reports already installed"
assert_eq "$before" "$(cat "$settings")"                  "second run leaves the file byte-identical"

# settings.local.json is never touched.
mkdir -p "$_ih_root/local/.claude"
printf '{"permissions":{"allow":["Bash"]}}\n' > "$_ih_root/local/.claude/settings.local.json"
cmd_install_hooks "$_ih_root/local" >/dev/null
assert_eq '{"permissions":{"allow":["Bash"]}}' "$(cat "$_ih_root/local/.claude/settings.local.json")" \
  "settings.local.json untouched"
assert_contains "$(cat "$_ih_root/local/.claude/settings.json")" 'ExitWorktree' \
  "settings.json created alongside settings.local.json"

# Merge into an existing file: unrelated keys survive, existing hook events survive.
if command -v jq >/dev/null 2>&1; then
  mkdir -p "$_ih_root/existing/.claude"
  cat > "$_ih_root/existing/.claude/settings.json" <<'JSON'
{
  "model": "opus",
  "permissions": { "allow": ["Bash(ls:*)"] },
  "hooks": {
    "PreToolUse": [
      { "matcher": "Write", "hooks": [ { "type": "command", "command": "echo other" } ] }
    ]
  }
}
JSON
  cmd_install_hooks "$_ih_root/existing" >/dev/null
  ex="$_ih_root/existing/.claude/settings.json"
  assert_status 0 jq -e . "$ex"
  assert_eq 'opus' "$(jq -r '.model' "$ex")"                       "unrelated top-level key preserved"
  assert_eq 'Bash(ls:*)' "$(jq -r '.permissions.allow[0]' "$ex")"  "unrelated nested key preserved"
  assert_eq 'echo other' "$(jq -r '.hooks.PreToolUse[] | select(.matcher=="Write") | .hooks[0].command' "$ex")" \
    "foreign PreToolUse hook preserved"
  assert_eq 1 "$(jq '[.hooks.PreToolUse[] | select(.matcher=="ExitWorktree")] | length' "$ex")" \
    "guard added as its own ExitWorktree entry"
  assert_eq 1 "$(jq '.hooks.PostToolUse | length' "$ex")"          "PostToolUse created by the merge"

  # Idempotent merge: re-running adds nothing.
  cmd_install_hooks "$_ih_root/existing" >/dev/null
  assert_eq 2 "$(jq '.hooks.PreToolUse | length' "$ex")"           "merge does not duplicate on re-run"

  # A matcher that already exists but wires a different command gets the guard appended
  # to its own hooks array rather than a second matcher entry.
  mkdir -p "$_ih_root/samematcher/.claude"
  cat > "$_ih_root/samematcher/.claude/settings.json" <<'JSON'
{ "hooks": { "PreToolUse": [ { "matcher": "ExitWorktree", "hooks": [ { "type": "command", "command": "echo mine" } ] } ] } }
JSON
  cmd_install_hooks "$_ih_root/samematcher" >/dev/null
  sm="$_ih_root/samematcher/.claude/settings.json"
  assert_eq 1 "$(jq '.hooks.PreToolUse | length' "$sm")"           "existing matcher entry reused"
  assert_eq 2 "$(jq '.hooks.PreToolUse[0].hooks | length' "$sm")"  "guard appended to the existing matcher"
else
  skip_test "jq merge path (jq absent)"
fi

# No jq: a missing file is still written in full...
mkdir -p "$_ih_root/nojq_fresh"
out3="$(sails_has_jq() { return 1; }; cmd_install_hooks "$_ih_root/nojq_fresh")"
assert_contains "$out3" 'wrote'                           "no-jq fresh install still writes the file"
assert_contains "$(cat "$_ih_root/nojq_fresh/.claude/settings.json")" 'EnterWorktree' \
  "no-jq fresh install writes both hooks"

# ...but an existing file is left alone, with manual instructions on stderr and a non-zero exit.
mkdir -p "$_ih_root/nojq_existing/.claude"
printf '{"model":"opus"}\n' > "$_ih_root/nojq_existing/.claude/settings.json"
code=0
err="$(sails_has_jq() { return 1; }; cmd_install_hooks "$_ih_root/nojq_existing" 2>&1 >/dev/null)" || code=$?
assert_eq 1 "$code"                                       "no-jq + existing file exits non-zero"
assert_eq '{"model":"opus"}' "$(cat "$_ih_root/nojq_existing/.claude/settings.json")" \
  "no-jq + existing file is not rewritten"
assert_contains "$err" 'merge this into the file by hand' "prints manual instructions"
assert_contains "$err" 'ExitWorktree'                     "manual instructions include the JSON"

# adopt's warning fires only while the hook is missing.
mkdir -p "$_ih_root/warn"
warn="$(sails_warn_missing_guard_hook "$_ih_root/warn" 2>&1)"
assert_contains "$warn" 'sails install-hooks'             "missing hook names the fix"
cmd_install_hooks "$_ih_root/warn" >/dev/null
assert_eq '' "$(sails_warn_missing_guard_hook "$_ih_root/warn" 2>&1)" \
  "no warning once the hook is installed"

rm -rf "$_ih_root"
