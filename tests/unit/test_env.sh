tmp="$(mktemp -d)"; f="$tmp/.env"
printf 'APP_PORT=80\nFORWARD_APP_PORT=8000\nAPP_URL=http://old\n' > "$f"

# replace existing, with a value containing slashes/colons
env_set "$f" APP_URL 'http://localhost:8200'
assert_eq 'http://localhost:8200' "$(env_get "$f" APP_URL)" "replace value with slashes"

# anchored: APP_PORT must not touch FORWARD_APP_PORT
env_set "$f" APP_PORT 8200
assert_eq '8200' "$(env_get "$f" APP_PORT)"        "APP_PORT replaced"
assert_eq '8000' "$(env_get "$f" FORWARD_APP_PORT)" "FORWARD_APP_PORT untouched"

# append a missing key
env_set "$f" REDIS_QUEUE myslug
assert_eq 'myslug' "$(env_get "$f" REDIS_QUEUE)" "append new key"

# newline-safe append onto a file WITHOUT a trailing newline
printf 'NO_NL=1' > "$f"
env_set "$f" SECOND two
assert_eq '1'   "$(env_get "$f" NO_NL)"  "first key intact after no-newline append"
assert_eq 'two' "$(env_get "$f" SECOND)" "second key appended on its own line"

# Values containing sed-significant characters survive round-trip.
env_set "$f" ESC_BS 'back\slash'
assert_eq 'back\slash' "$(env_get "$f" ESC_BS)" "value with backslash"
env_set "$f" ESC_AMP 'price=10&tax=1'
assert_eq 'price=10&tax=1' "$(env_get "$f" ESC_AMP)" "value with ampersand"
env_set "$f" ESC_PIPE 'pipe|delimited'
assert_eq 'pipe|delimited' "$(env_get "$f" ESC_PIPE)" "value with pipe delimiter"

# Replace-all: a duplicated key has every occurrence rewritten.
printf 'DUP=one\nDUP=one\n' > "$f"
env_set "$f" DUP two
assert_eq 'two' "$(env_get "$f" DUP)" "duplicate key replaced (last occurrence)"
assert_eq 0 "$(grep -c '^DUP=one$' "$f")" "no stale duplicate-key lines remain"

rm -rf "$tmp"
