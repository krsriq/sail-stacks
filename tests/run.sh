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

printf '\n%d run, %d failed\n' "$SWT_TESTS_RUN" "$SWT_TESTS_FAIL"
[[ "$SWT_TESTS_FAIL" -eq 0 ]]
