out="$(render_override sail sc-international_sail laravel.test mysql mailpit rustfs)"
assert_contains "$out" "networks:"                       "has networks block"
assert_contains "$out" "  sail:"                         "redefines the app network key"
assert_contains "$out" "external: true"                  "marks it external"
assert_contains "$out" "name: sc-international_sail"      "points at resolved network"
assert_contains "$out" "  mysql:"                         "disables mysql"
assert_contains "$out" "profiles: [\"swt-disabled\"]"   "uses swt-disabled profile"
assert_contains "$out" "  rustfs:"                        "disables rustfs"
# app service IS overridden, but only to clear depends_on (so profiled-out infra
# doesn't invalidate the project) — never with a networks list (would append a 2nd net).
assert_contains "$out" "  laravel.test:"                  "overrides the app service"
assert_contains "$out" "depends_on: !reset null"          "clears the app's depends_on"
case "$out" in
  *"laravel.test:"*"networks:"*) assert_eq no yes "app service must not get a networks list" ;;
  *) assert_eq ok ok "app service has no networks list" ;;
esac

# pipe it through docker compose to prove it's valid YAML merged onto a base (no Docker daemon needed for `config`)
tmp="$(mktemp -d)"
cat > "$tmp/compose.yaml" <<'EOF'
services:
  laravel.test:
    image: nginx
    networks: [sail]
  mysql:
    image: mysql
    networks: [sail]
networks:
  sail:
    driver: bridge
EOF
render_override sail real_net laravel.test mysql > "$tmp/compose.sail-worktree.yaml"
if ( cd "$tmp" && docker compose -f compose.yaml -f compose.sail-worktree.yaml config >/dev/null 2>&1 ); then
  cfg="$( cd "$tmp" && docker compose -f compose.yaml -f compose.sail-worktree.yaml config 2>/dev/null )"
  assert_contains "$cfg" "external: true" "merged override marks the network external"
else
  skip_test "compose config unavailable (docker compose not usable)"
fi
rm -rf "$tmp"
