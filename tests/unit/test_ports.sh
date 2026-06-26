assert_eq 8200 "$(next_free_port 8200)"                 "no used -> base"
assert_eq 8202 "$(next_free_port 8200 8200 8201)"       "skip consecutive used"
assert_eq 8201 "$(next_free_port 8200 8200 8202)"       "fill first gap"
assert_eq 5274 "$(next_free_port 5274 9999)"            "unrelated used ignored"
