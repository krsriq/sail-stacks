# swt_test_db_name: MySQL's 64-char identifier limit and the test_* namespace prune protects.

# Short slug: unchanged.
assert_eq "testing_feature_x" "$(swt_test_db_name 'testing' 'feature_x' 'feature/x')" "short name passthrough"

# A slug long enough to break the unfitted `${test_base}_${slug}` stays within 64 chars.
long_branch='feature/a-really-long-descriptive-branch-name-that-keeps-going-and-going'
long="$(swt_slugify "$long_branch")"
assert_status 0 test "${#long}" -ge 57
tdbname="$(swt_test_db_name 'testing' "$long" "$long_branch")"
assert_status 0 test "${#tdbname}" -le 64
case "$tdbname" in
  testing_*_[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]) assert_eq ok ok "long name ends with 6-hex hash" ;;
  *) assert_eq "ends-with-hash" "$tdbname" "long name ends with 6-hex hash" ;;
esac

# A test_* slug would land in the namespace _prune_db_where excludes — mangled instead.
protected="$(_prune_db_where laravel testing)"
assert_contains "$protected" "NOT LIKE 'testing\\_test\\_%'" "prune protects the testing_test_ namespace"
assert_eq "testing_wt_test_flow" "$(swt_test_db_name 'testing' 'test_flow' 'test/flow')" "test_ slug is mangled out of the protected namespace"
assert_eq "testing_wt_test" "$(swt_test_db_name 'testing' 'test' 'test')" "bare test slug is mangled too"
assert_eq "testing_testing_x" "$(swt_test_db_name 'testing' 'testing_x' 'testing/x')" "non-test_ prefix is left alone"

# A long test_* slug is mangled before fitting, so the hash suffix can't restore the prefix.
long_test_branch='test/a-really-long-descriptive-branch-name-that-keeps-going-and-going'
long_test="$(swt_test_db_name 'testing' "$(swt_slugify "$long_test_branch")" "$long_test_branch")"
assert_status 0 test "${#long_test}" -le 64
case "$long_test" in
  testing_test_*) assert_eq no yes "long test_ slug must not land in the protected namespace" ;;
  *)              assert_eq ok ok  "long test_ slug stays out of the protected namespace" ;;
esac

# Deterministic: same inputs, same name.
assert_eq "$tdbname" "$(swt_test_db_name 'testing' "$long" "$long_branch")" "same input yields the same name"
