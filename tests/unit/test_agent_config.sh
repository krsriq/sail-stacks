# link_agent_config: symlinking a main checkout's gitignored agent config into a worktree.
# Pure — filesystem only, no Docker, no git.
tmp="$(mktemp -d)"

mkdir -p "$tmp/main/.claude/skills/backend" "$tmp/main/.claude/agents" "$tmp/wt"
echo 'main instructions' > "$tmp/main/CLAUDE.md"
echo 'skill' > "$tmp/main/.claude/skills/backend/SKILL.md"
echo '{}' > "$tmp/main/.mcp.json"

out="$(link_agent_config "$tmp/wt" "$tmp/main")"

assert_eq 'main instructions' "$(cat "$tmp/wt/CLAUDE.md")" "CLAUDE.md readable through the link"
assert_eq 'skill' "$(cat "$tmp/wt/.claude/skills/backend/SKILL.md")" "nested skill readable through the link"
assert_contains "$out" 'CLAUDE.md' "reports what it linked"

# Links, not copies: a main-side edit is live in the worktree without re-running adopt.
echo 'edited' > "$tmp/main/CLAUDE.md"
assert_eq 'edited' "$(cat "$tmp/wt/CLAUDE.md")" "main-side edit visible in worktree"

# Absent in main => no dangling link left behind (AGENTS.md was never created).
[[ -e "$tmp/wt/AGENTS.md" || -L "$tmp/wt/AGENTS.md" ]] \
  && _swt_report fail "absent source not linked" || _swt_report ok "absent source not linked"

# Existing worktree content wins — a branch's own tracked file is never replaced by a link.
mkdir -p "$tmp/wt2"
echo 'worktree owns this' > "$tmp/wt2/CLAUDE.md"
link_agent_config "$tmp/wt2" "$tmp/main" >/dev/null
assert_eq 'worktree owns this' "$(cat "$tmp/wt2/CLAUDE.md")" "existing worktree file not overwritten"

# Re-running (adopt --force) is idempotent: links already in place are left alone, nothing reported.
out2="$(link_agent_config "$tmp/wt" "$tmp/main")"
assert_eq '' "$out2" "second run is a no-op"

# Configured set is honoured, including the empty opt-out.
mkdir -p "$tmp/wt3" "$tmp/wt4"
SWT_AGENT_CONFIG_PATHS='.mcp.json' link_agent_config "$tmp/wt3" "$tmp/main" >/dev/null
assert_eq '{}' "$(cat "$tmp/wt3/.mcp.json")" "configured path linked"
[[ -e "$tmp/wt3/CLAUDE.md" ]] \
  && _swt_report fail "unconfigured path skipped" || _swt_report ok "unconfigured path skipped"
SWT_AGENT_CONFIG_PATHS='' link_agent_config "$tmp/wt4" "$tmp/main" >/dev/null
assert_eq '' "$(ls -A "$tmp/wt4")" "empty setting disables linking"

# Paths escaping the worktree are refused rather than written outside it (the source exists,
# so only the guard can stop it).
mkdir -p "$tmp/wt5"
echo 'outside' > "$tmp/escaped"
SWT_AGENT_CONFIG_PATHS='../escaped /etc/passwd' link_agent_config "$tmp/wt5" "$tmp/main" >/dev/null
assert_eq '' "$(ls -A "$tmp/wt5")" "escaping paths refused"

rm -rf "$tmp"
