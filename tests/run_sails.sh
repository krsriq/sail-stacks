#!/usr/bin/env bash
# Runs the sails unit tests in their OWN process, so sails's cmd_*/main don't
# clobber sail-worktree's same-named functions in tests/run.sh.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/.." && pwd)"

source "$here/lib.sh"
source "$root/lib/sail-common.sh"
source "$root/bin/sails"
# bin/sails runs `set -euo pipefail`; sourcing it leaks -e into this runner. Turn it
# back off so a test's own nonzero-but-expected command can't abort the whole run.
set +e

for t in "$here"/unit/sails_*.sh; do
  [[ -e "$t" ]] || continue
  printf '\n# %s\n' "$(basename "$t")"
  source "$t"
done

printf '\n[sails] %d run, %d failed\n' "$SWT_TESTS_RUN" "$SWT_TESTS_FAIL"
[[ "$SWT_TESTS_FAIL" -eq 0 ]]
