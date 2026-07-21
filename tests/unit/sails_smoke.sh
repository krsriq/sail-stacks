# The scaffold sources without error and exposes its version + dispatch.
assert_eq "sails 0.1.0" "$(main --version)"        "version dispatch"
# Unknown subcommands forward the ORIGINAL argv to plain sail (resolved via
# SAILS_SAIL_BIN here so the host's real sail/vendor dirs can't leak in).
_smoke_tmp="$(mktemp -d)"
printf '#!/usr/bin/env bash\necho "forwarded:$*"\n' > "$_smoke_tmp/sail"
chmod +x "$_smoke_tmp/sail"
_fwd_out="$(SAILS_SAIL_BIN="$_smoke_tmp/sail" main npm run dev 2>/dev/null)"
assert_eq "forwarded:npm run dev" "$_fwd_out"            "unknown subcommand forwards argv to sail"
_fwd_err="$(SAILS_SAIL_BIN="$_smoke_tmp/sail" main npm run dev 2>&1 >/dev/null)"
assert_contains "$_fwd_err" "forwarding to sail"         "forwarding leaves a stderr breadcrumb"
_smoke_no_sail() { (SAILS_SAIL_BIN="$_smoke_tmp/absent" main bogus-subcommand); }
assert_status 2 _smoke_no_sail                           "unknown subcommand w/o sail -> status 2"
_smoke_fwd_status() { (SAILS_SAIL_BIN="$_smoke_tmp/fail" main ps); }
printf '#!/usr/bin/env bash\nexit 7\n' > "$_smoke_tmp/fail"
chmod +x "$_smoke_tmp/fail"
assert_status 7 _smoke_fwd_status                        "forwarded exit status propagates"
rm -rf "$_smoke_tmp"
assert_contains "$(usage)" "sails up"               "usage lists up"
# Tunable defaults are visible after sourcing.
assert_eq 33000 "$SAILS_DB_BASE"                         "db band base default"
assert_eq 5500  "$SAILS_VITE_BASE"                       "vite base disjoint from SWT 5274"
