# The scaffold sources without error and exposes its version + dispatch.
assert_eq "sails 0.1.0" "$(main --version)"        "version dispatch"
assert_status 2 main bogus-subcommand                    "unknown subcommand -> status 2"
assert_contains "$(usage)" "sails up"               "usage lists up"
# Tunable defaults are visible after sourcing.
assert_eq 33000 "$SAILS_DB_BASE"                         "db band base default"
assert_eq 5500  "$SAILS_VITE_BASE"                       "vite base disjoint from SWT 5274"
