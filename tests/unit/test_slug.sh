swt_hash_out="$(swt_short_hash 'some-branch-name')"

assert_eq "feature_foo_bar" "$(swt_slugify 'Feature/Foo-Bar')" "mixed case + slashes"
assert_eq "hotfix_123"      "$(swt_slugify 'hotfix/123')"      "trailing digits ok"
assert_eq "wt_2024_release" "$(swt_slugify '2024-release')"    "leading digit gets wt_ prefix"
assert_eq "a_b"             "$(swt_slugify '__a..b__')"        "collapse + trim underscores"
assert_eq 6 "${#swt_hash_out}" "hash is 6 chars (set below)"
