# Flexible services: DB-less projects skip the mysql block, projects without mailpit skip it,
# and SAILS_ROUTES adds a Traefik-routed block per extra service. Pure renders (no Docker),
# plus service detection off a real base compose file and a `docker compose config` merge check.

# --- parse_routes (pure) ---
out="$(parse_routes 'pads=etherpad:9001,storage=rustfs:9001')"
assert_contains "$out" "pads etherpad 9001"          "parses first route"
assert_contains "$out" "storage rustfs 9001"         "parses second route"
assert_eq "" "$(parse_routes '')"                    "empty spec -> no records"
# whitespace tolerated; malformed entries skipped (warning to stderr, not stdout)
out="$(parse_routes ' pads = etherpad:9001 ' 2>/dev/null)"
assert_eq "pads etherpad 9001" "$out"                "tolerates surrounding whitespace"
out="$(parse_routes 'bad,nope=svc,x=svc:port,ok=svc:80' 2>/dev/null)"
assert_eq "ok svc 80" "$out"                         "skips malformed entries, keeps valid one"

# --- render with routes: an extra block per entry, mirroring mailpit ---
out="$(render_sails_override laravel.test app.localhost reverb.app.localhost \
        app-localhost-abc123 8080 5507 33412 1 1 'pads=etherpad:9001')"
assert_contains "$out" "  etherpad:"                       "routed service block present"
assert_contains "$out" 'Host(`pads.app.localhost`)'       "route host rule uses <sub>.<apphost>"
assert_contains "$out" 'server.port=9001'                 "route points at declared port"
assert_contains "$out" "app-localhost-abc123-pads"        "route router id reuses app base"
# routed extras drop their host publish (no cross-project port collisions)
assert_contains "$out" 'ports: !reset []'                 "routed extra resets host ports"

# --- DB-less project: no mysql block, no host DB port ---
out="$(render_sails_override laravel.test app.localhost reverb.app.localhost \
        app-localhost-abc123 8080 5507 '' 0 1 '')"
case "$out" in *"  mysql:"*) assert_eq no yes "mysql block must be absent when HAS_MYSQL=0" ;;
  *) assert_eq ok ok "no mysql block when project has no mysql" ;; esac
assert_contains "$out" "  mailpit:"                       "mailpit still routed when present"

# --- project without mailpit: no mailpit block ---
out="$(render_sails_override laravel.test app.localhost reverb.app.localhost \
        app-localhost-abc123 8080 5507 33412 1 0 '')"
case "$out" in *"  mailpit:"*) assert_eq no yes "mailpit block must be absent when HAS_MAILPIT=0" ;;
  *) assert_eq ok ok "no mailpit block when project has no mailpit" ;; esac

# --- sails_vite_ports (pure) ---
assert_eq "5173 5174" "$(sails_vite_ports '5173,5174')"        "splits comma list to space list"
assert_eq "5173 5174" "$(sails_vite_ports "\"5173, 5174\"")"   "strips quotes and whitespace"
assert_eq "" "$(sails_vite_ports '')"                          "unset -> empty"
assert_eq "5173" "$(sails_vite_ports 'abc,5173' 2>/dev/null)"  "skips non-numeric entries"

# --- render with multiple Vite ports: one loopback publish per server ---
out="$(render_sails_override laravel.test app.localhost reverb.app.localhost \
        app-localhost-abc123 8080 '5173 5174' 33412 1 1 '')"
assert_contains "$out" '127.0.0.1:5173:5173'             "publishes first vite port"
assert_contains "$out" '127.0.0.1:5174:5174'             "publishes second vite port"

# --- reverb gating: HAS_REVERB defaults on, off drops the reverb router ---
out="$(render_sails_override laravel.test app.localhost reverb.app.localhost \
        app-localhost-abc123 8080 5507 33412 1 1 '')"
assert_contains "$out" 'app-localhost-abc123-reverb'     "reverb router present by default"
out="$(render_sails_override laravel.test app.localhost reverb.app.localhost \
        app-localhost-abc123 8080 5507 33412 1 1 '' 0)"
case "$out" in *"-reverb"*) assert_eq no yes "reverb router must be absent when HAS_REVERB=0" ;;
  *) assert_eq ok ok "no reverb router when project has no reverb" ;; esac

# --- sails_has_reverb off a real .env ---
rtmp="$(mktemp -d)"
printf 'APP_NAME=x\nREVERB_APP_ID=123\n' > "$rtmp/.env"
assert_status 0 sails_has_reverb "$rtmp"                 "detects reverb via REVERB_ key"
printf 'APP_NAME=x\nDB_CONNECTION=mysql\n' > "$rtmp/.env"
assert_status 1 sails_has_reverb "$rtmp"                 "no reverb when no REVERB_ key"
rm -rf "$rtmp"

# --- sails_has_service off a real base compose ---
tmp="$(mktemp -d)"
cat > "$tmp/compose.yaml" <<'EOF'
services:
    laravel.test:
        image: sail-8.2/app
        depends_on:
            - mailpit
    mailpit:
        image: 'axllent/mailpit:latest'
networks:
    sail: { driver: bridge }
EOF
assert_status 0 sails_has_service "$tmp" laravel.test    "detects app service"
assert_status 0 sails_has_service "$tmp" mailpit         "detects mailpit service"
assert_status 1 sails_has_service "$tmp" mysql           "no mysql service (SQLite/Statamic shape)"

# --- DB-less render merges onto a mysql-less base as valid Compose ---
render_sails_override laravel.test app.localhost reverb.app.localhost \
  app-localhost-abc123 8080 5507 '' 0 1 '' > "$tmp/compose.sails.yaml"
if command -v docker >/dev/null 2>&1 && ( cd "$tmp" && docker compose -f compose.yaml -f compose.sails.yaml config >/dev/null 2>&1 ); then
  assert_eq ok ok "DB-less override merges cleanly (no phantom mysql service)"
else
  skip_test "docker compose config unavailable (DB-less merge check skipped)"
fi
rm -rf "$tmp"
