# hooks/sail-worktree-guard.sh — event gating. The guard is standalone, so it runs as a
# child process fed the hook JSON on stdin.

guard() { # JSON
  printf '%s' "$1" | bash "$root/hooks/sail-worktree-guard.sh"
}

_g_root="$(mktemp -d)"

mkdir -p "$_g_root/sail"
: > "$_g_root/sail/artisan"
printf 'services:\n  laravel.test:\n    image: sail-8.4/app\n' > "$_g_root/sail/docker-compose.yml"
assert_contains \
  "$(guard "{\"hook_event_name\":\"PostToolUse\",\"tool_name\":\"EnterWorktree\",\"cwd\":\"$_g_root/sail\"}")" \
  'sail-worktree adopt' "EnterWorktree reminds inside a Sail project"

mkdir -p "$_g_root/plain"
assert_eq '' \
  "$(guard "{\"hook_event_name\":\"PostToolUse\",\"tool_name\":\"EnterWorktree\",\"cwd\":\"$_g_root/plain\"}")" \
  "EnterWorktree is silent in a non-Laravel repo"

mkdir -p "$_g_root/nonsail"
: > "$_g_root/nonsail/artisan"
printf 'services:\n  web:\n    image: nginx\n' > "$_g_root/nonsail/compose.yaml"
assert_eq '' \
  "$(guard "{\"hook_event_name\":\"PostToolUse\",\"tool_name\":\"EnterWorktree\",\"cwd\":\"$_g_root/nonsail\"}")" \
  "EnterWorktree is silent when the compose file isn't Sail's"

mkdir -p "$_g_root/wired"
: > "$_g_root/wired/compose.sail-worktree.yaml"
code=0
err="$(guard "{\"hook_event_name\":\"PreToolUse\",\"tool_name\":\"ExitWorktree\",\"cwd\":\"$_g_root/wired\"}" 2>&1 >/dev/null)" || code=$?
assert_eq 2 "$code"                       "ExitWorktree is blocked while the marker is present"
assert_contains "$err" 'sail-worktree teardown' "block tells the agent to tear down first"

code=0
guard "{\"hook_event_name\":\"PreToolUse\",\"tool_name\":\"ExitWorktree\",\"cwd\":\"$_g_root/plain\"}" >/dev/null 2>&1 || code=$?
assert_eq 0 "$code"                       "ExitWorktree passes without the marker"

rm -rf "$_g_root"
