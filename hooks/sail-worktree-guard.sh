#!/usr/bin/env bash
# Claude Code hook guard for sail-worktree — enforces what prompt instructions alone can't
# guarantee (lighter models skip them). Wire it up per hooks/README.md:
#
#   PreToolUse[ExitWorktree]  — BLOCK removing a worktree whose Sail infra is still
#                               wired (compose.sail-worktree.yaml present). Action
#                               "keep" passes: `sails cleanup` finishes the job.
#   PostToolUse[EnterWorktree] — in a Sail project, tell the agent how to start and finish.
#
# Escape hatch: SWT_GUARD_DISABLE=1 skips all checks.
set -euo pipefail

[[ -n "${SWT_GUARD_DISABLE:-}" ]] && exit 0

input="$(cat)"

# Read a top-level or tool_input string field from the hook's stdin JSON. jq when available;
# otherwise a sed fallback good enough for the simple values we need (paths, names).
json_get() { # KEY
  if command -v jq >/dev/null 2>&1; then
    printf '%s' "$input" | jq -r --arg k "$1" '.[$k] // .tool_input[$k]? // empty'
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
    [[ "$(json_get action)" == keep ]] && exit 0
    # cwd may be a subfolder.
    root="$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null || true)"
    root="${root:-$cwd}"
    if [[ -n "$root" && -f "$root/compose.sail-worktree.yaml" ]]; then
      branch="$(git -C "$root" symbolic-ref --short -q HEAD 2>/dev/null || true)"
      # Exit 2 blocks the tool call; stderr is fed back to the agent.
      echo "BLOCKED: this would leave the worktree's container and databases behind. Nothing was removed." >&2
      echo "1. Call ExitWorktree with action \"keep\"." >&2
      echo "2. In the main checkout run: sails cleanup ${branch:-<branch>}" >&2
      exit 2
    fi
    ;;
  PostToolUse:EnterWorktree)
    is_sail_project "$cwd" || exit 0
    finish="To finish: ExitWorktree with action 'keep', then 'sails cleanup <branch>' in the main checkout."
    if [[ -f "$cwd/compose.sail-worktree.yaml" ]]; then
      start="This worktree is already set up. If its app is not running: sails worktree up."
    else
      start="Laravel Sail project: run 'sails adopt' in this worktree before anything else."
    fi
    printf '{"hookSpecificOutput":{"hookEventName":"PostToolUse","additionalContext":"%s"}}\n' "$start $finish"
    ;;
esac
exit 0
