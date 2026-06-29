# Run the script as a child process so `main` actually executes.
swt() { bash bin/sail-worktree "$@"; }

assert_contains "$(swt --version 2>&1)" "$SWT_VERSION" "--version prints version"
assert_contains "$(swt --help 2>&1)"    "Usage:"       "--help prints usage"
assert_contains "$(swt 2>&1 || true)"   "Usage:"       "no args prints usage"
assert_status 2 swt bogus-subcommand
assert_contains "$(swt create 2>&1 || true)" "branch"  "create without branch explains the arg"
assert_contains "$(swt --help 2>&1)" "adopt"    "--help lists adopt"
assert_contains "$(swt --help 2>&1)" "teardown" "--help lists teardown"
assert_status 2 swt adopt stray-arg
assert_contains "$(swt --help 2>&1)" "up [<branch>]" "--help shows up's branch is optional"
