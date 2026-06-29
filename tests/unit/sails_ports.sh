# --- hash-seeded DB port: deterministic and in-band ---
s1="$(sails_db_seed gru_hub)"
s2="$(sails_db_seed gru_hub)"
assert_eq "$s1" "$s2"                                    "same slug -> same seed"
[[ "$s1" -ge 33000 && "$s1" -le 33899 ]] \
  && assert_eq ok ok "seed in band 33000-33899 [$s1]" \
  || assert_eq "in-band" "out-of-band [$s1]" "seed band"
# a different slug generally lands elsewhere (not a hard guarantee, but true here)
assert_eq no "$([[ "$(sails_db_seed sc_international)" == "$s1" ]] && echo yes || echo no)" \
  "distinct slugs get distinct seeds (these two)"

# --- marker-glob dir source + allocator uniqueness across siblings ---
# NB: env overrides and the _host_bound stub live INSIDE the command-substitution
# subshells (so they don't leak to sibling test files sourced in the same runner),
# but the assertions run in the PARENT shell — an assert inside a ( ) subshell
# increments SWT_TESTS_FAIL only in that subshell, so the runner would report green
# even on a real failure.
rd="$(mktemp -d)"
mkdir -p "$rd/a" "$rd/b" "$rd/c"
: > "$rd/a/compose.sails.yaml"; printf 'FORWARD_DB_PORT=33050\n' > "$rd/a/.env"
: > "$rd/b/compose.sails.yaml"; printf 'FORWARD_DB_PORT=33051\n' > "$rd/b/.env"
# c has NO marker -> must be invisible to discovery
printf 'FORWARD_DB_PORT=33052\n' > "$rd/c/.env"

dirs="$(
  SAILS_ROOTS="$rd"; SAILS_ROOTS="$rd"
  _sails_project_dirs | sort | tr '\n' ' '
)"
assert_eq "$rd/a $rd/b " "$dirs"                         "glob finds only marked dirs"

# seed 33050 is taken by a, 33051 by b -> allocator must skip to 33052
alloc="$(
  SAILS_ROOTS="$rd"; SAILS_ROOTS="$rd"
  _host_bound() { return 1; }   # stub: nothing host-bound in the test
  allocate_port FORWARD_DB_PORT 33050 _sails_project_dirs
)"
assert_eq 33052 "$alloc"                                 "allocator skips sibling-reserved DB ports"
rm -rf "$rd"
