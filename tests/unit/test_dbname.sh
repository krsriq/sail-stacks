# Short slug: unchanged.
assert_eq "app_feature_x" "$(swt_db_name 'app' 'feature_x' 'feature/x')" "short name passthrough"

# Long slug: result stays within 64 chars and ends with a 6-hex hash.
long="$(swt_slugify 'this-is-a-really-really-really-long-feature-branch-name-indeed')"
db="$(swt_db_name 'someproductiondbname' "$long" 'this-is-a-really-really-really-long-feature-branch-name-indeed')"
assert_status 0 test "${#db}" -le 64
case "$db" in
  *_[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]) assert_eq ok ok "ends with 6-hex hash" ;;
  *) assert_eq "ends-with-hash" "$db" "ends with 6-hex hash" ;;
esac
