#!/usr/bin/env bash
# Claude Code hook guard for sail-worktree — deterministic enforcement of the
# teardown-before-exit ordering that prompt instructions alone can't guarantee
# (lighter models skip them). Wire it up per hooks/README.md:
#
#   PreToolUse[ExitWorktree]  — BLOCK leaving a worktree whose Sail infra is still
#                               wired (compose.sail-worktree.yaml present), telling
#                               the agent to run `sail-worktree teardown` first.
#   PostToolUse[EnterWorktree] — in a Sail project, feed the agent a reminder to run
#                               `sail-worktree adopt`.
#
# Escape hatch: SWT_GUARD_DISABLE=1 skips all checks.
set -euo pipefail

[[ -n "${SWT_GUARD_DISABLE:-}" ]] && exit 0

input="$(cat)"

# Read a top-level string field from the hook's stdin JSON. jq when available;
# otherwise a sed fallback good enough for the simple values we need (paths, names).
json_get() { # KEY
  if command -v jq >/dev/null 2>&1; then
    printf '%s' "$input" | jq -r --arg k "$1" '.[$k] // empty'
  else
    printf '%s' "$input" | sed -n 's/.*"'"$1"'"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n1
  fi
}

# Cheap, dependency-free Sail check: a fresh worktree has no vendor/, so go by the
# app skeleton plus a base compose file that mentions Sail.
is_sail_project() { # DIR
  local dir="$1" candidate
  [[ -n "$dir" && -f "$dir/artisan" ]] || return 1
  for candidate in compose.yaml compose.yml docker-compose.yml docker-compose.yaml; do
    if [[ -f "$dir/$candidate" ]] && grep -qE 'laravel\.test|sail' "$dir/$candidate"; then
      return 0
    fi
  done
  return 1
}

event="$(json_get hook_event_name)"
tool="$(json_get tool_name)"
cwd="$(json_get cwd)"

case "$event:$tool" in
  PreToolUse:ExitWorktree)
    if [[ -n "$cwd" && -f "$cwd/compose.sail-worktree.yaml" ]]; then
      # Exit 2 blocks the tool call; stderr is fed back to the agent.
      echo "BLOCKED: this worktree's Sail infra is still wired (compose.sail-worktree.yaml present)." >&2
      echo "Run 'sail-worktree teardown' here FIRST — it stops the container, drops the worktree DB," >&2
      echo "and reclaims root-owned files while the container is still up. Then retry ExitWorktree." >&2
      echo "If teardown cannot finish (MySQL unreachable), escape with 'sail-worktree teardown --force-unwire'" >&2
      echo "— or set SWT_GUARD_DISABLE=1 to skip this guard entirely." >&2
      exit 2
    fi
    ;;
  PostToolUse:EnterWorktree)
    is_sail_project "$cwd" || exit 0
    printf '{"hookSpecificOutput":{"hookEventName":"PostToolUse","additionalContext":"%s"}}\n' \
      "This project uses sail-worktree. Before running the app, artisan, or tests in this worktree, run 'sail-worktree adopt' here (invoke the sail-worktree skill if available). When the work is finished, run 'sail-worktree teardown' BEFORE ExitWorktree."
    ;;
esac
exit 0
