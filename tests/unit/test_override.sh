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

# --- native Traefik override -------------------------------------------------
nt="$(render_traefik_override sail sc_sail laravel.test proxy proxy \
        feat.sc-international.localhost reverb.feat.sc-international.localhost \
        feat-sc-international-localhost 8080 mysql mailpit rustfs)"
assert_contains "$nt" "  proxy:"                                   "declares proxy network key"
assert_contains "$nt" "name: proxy"                               "points proxy key at proxy net"
assert_contains "$nt" "name: sc_sail"                             "keeps the sail external net"
assert_contains "$nt" "depends_on: !reset null"                   "resets app depends_on"
assert_contains "$nt" "      - sail"                              "app joins sail net"
assert_contains "$nt" "      - proxy"                             "app joins proxy net"
assert_contains "$nt" "traefik.enable=true"                       "enables traefik on the app"
assert_contains "$nt" 'Host(`feat.sc-international.localhost`)'    "app router host rule"
assert_contains "$nt" 'Host(`reverb.feat.sc-international.localhost`)' "reverb router host rule"
assert_contains "$nt" "routers.feat-sc-international-localhost.service=feat-sc-international-localhost" "app router id from hostname"
assert_contains "$nt" "services.feat-sc-international-localhost-reverb.loadbalancer.server.port=8080"  "reverb bind port"
assert_contains "$nt" "profiles: [\"swt-disabled\"]"             "disables infra"
assert_contains "$nt" "  rustfs:"                                 "disables rustfs specifically"

# merge-validate onto a base (no daemon needed for `config`).
tmp2="$(mktemp -d)"
cat > "$tmp2/compose.yaml" <<'EOF'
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
render_traefik_override sail real_net laravel.test proxy proxy \
  feat.localhost reverb.feat.localhost feat-localhost 8080 mysql > "$tmp2/compose.sail-worktree.yaml"
if ( cd "$tmp2" && docker compose -f compose.yaml -f compose.sail-worktree.yaml config >/dev/null 2>&1 ); then
  cfg2="$( cd "$tmp2" && docker compose -f compose.yaml -f compose.sail-worktree.yaml config 2>/dev/null )"
  assert_contains "$cfg2" "traefik.enable" "merged native override keeps traefik labels"
else
  skip_test "compose config unavailable (docker compose not usable)"
fi
rm -rf "$tmp2"

# --- adopt --force / reuse_db: wire_worktree_env skips DB create+clone when reuse_db=1 -------
# Regression for the teardown->adopt round-trip: re-wiring must regenerate the override without
# recreating the worktree's own database. Runs in a subshell with the Docker/DB seams stubbed,
# so the redefinitions don't leak into later test files. SWT_DISABLE_TRAEFIK keeps it off Docker.
rd="$(mktemp -d)"; mkdir -p "$rd/main" "$rd/wt"
git init -q "$rd/wt"
printf 'APP_URL=http://localhost:8080\nDB_DATABASE=laravel\n' > "$rd/main/.env"
printf 'services:\n  laravel.test:\n    image: nginx\n' > "$rd/wt/compose.yaml"

reuse_wire() { # REUSE_DB LOGFILE -> records each DB mutation to LOGFILE
  local reuse="$1" lg="$2"; : > "$lg"
  (
    SWT_DISABLE_TRAEFIK=1
    db_create()     { printf 'create:%s\n' "$1" >> "$lg"; }
    db_clone()      { printf 'clone:%s->%s\n' "$1" "$2" >> "$lg"; }
    dc_main()       { printf 'laravel.test\nmysql\nmailpit\n'; }   # config --services
    allocate_port() { printf 8299; }
    wire_worktree_env "$rd/wt" testbr "$rd/main" testbr laravel_wt laravel laravel.test sail testnet 0 "$reuse"
  ) >/dev/null 2>&1 || true
}

reuse_wire 0 "$rd/r0.log"
assert_contains "$(cat "$rd/r0.log")" "create:laravel_wt"        "reuse_db=0 creates the DB"
assert_contains "$(cat "$rd/r0.log")" "clone:laravel->laravel_wt" "reuse_db=0 clones main data"
reuse_wire 1 "$rd/r1.log"
assert_eq "" "$(cat "$rd/r1.log")"                                "reuse_db=1 skips DB create+clone"
# either way the override is regenerated (the point of a re-wire).
assert_contains "$(cat "$rd/wt/compose.sail-worktree.yaml")" "swt-disabled" "re-wire regenerates the override"
assert_eq no "$([[ -e "$rd/wt/.gitignore" ]] && echo yes || echo no)" "wiring leaves the tracked .gitignore alone"
assert_contains "$(cat "$rd/wt/.git/info/exclude")" '/compose.sail-worktree.yaml' "wiring hides the override via info/exclude"
rm -rf "$rd"
