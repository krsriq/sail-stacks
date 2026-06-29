#!/usr/bin/env bash
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/.." && pwd)"

source "$here/lib.sh"
# Source the script under test (source guard prevents main from running).
source "$root/bin/sail-worktree"

for t in "$here"/unit/test_*.sh; do
  [[ -e "$t" ]] || continue
  printf '\n# %s\n' "$(basename "$t")"
  source "$t"
done

printf '\n[worktree] %d run, %d failed\n' "$SWT_TESTS_RUN" "$SWT_TESTS_FAIL"
wt_ok=0; [[ "$SWT_TESTS_FAIL" -eq 0 ]] || wt_ok=1

# sails tests run in a child process (isolated main/cmd_* namespace).
bash "$here/run_sails.sh"; sails_ok=$?

[[ "$wt_ok" -eq 0 && "$sails_ok" -eq 0 ]]
