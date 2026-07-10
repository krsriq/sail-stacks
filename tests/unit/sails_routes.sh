# Flexible services under the two-primitive model: routes (hostname HTTP via Traefik) +
# publishes (loopback TCP). Covers the pure parsers (parse_routes, sails_publish_spec,
# sails_compose_ports, resolve_port_token), publish derivation (sails_build_publishes),
# render shapes (DB-less, no-mailpit, extra routes, multi-publish), service/reverb
# detection, and a `docker compose config` merge validity check.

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

# --- sails_publish_spec (pure) ---
assert_eq "5173 5174" "$(sails_publish_spec '5173,5174')"        "splits comma list to space list"
assert_eq "5173 5174" "$(sails_publish_spec "\"5173, 5174\"")"   "strips quotes and whitespace"
assert_eq "" "$(sails_publish_spec '')"                          "unset -> empty"
assert_eq "5173" "$(sails_publish_spec 'abc,5173' 2>/dev/null)"  "skips non-numeric entries"

# --- render: extra route entry mirrors mailpit (proxy join, reset ports, hostname route) ---
routes="@ laravel.test 80
pads etherpad 9001"
out="$(render_sails_override app.localhost app-localhost-abc123 "$routes" "laravel.test 5507 5507")"
assert_contains "$out" "  etherpad:"                       "routed service block present"
assert_contains "$out" 'Host(`pads.app.localhost`)'       "route host rule uses <sub>.<apphost>"
assert_contains "$out" 'server.port=9001'                 "route points at declared port"
assert_contains "$out" "app-localhost-abc123-pads"        "route router id reuses app base"
assert_contains "$out" 'ports: !reset []'                 "routed extra resets host ports"

# --- two routes on ONE service merge into a single block (no duplicate YAML keys) ---
routes="@ laravel.test 80
reverb laravel.test 8080"
out="$(render_sails_override app.localhost r-abc "$routes" "")"
assert_eq "1" "$(printf '%s\n' "$out" | grep -c '^  laravel.test:$')" "one service block for multiple routes"
assert_contains "$out" 'Host(`app.localhost`)'            "apex route present"
assert_contains "$out" 'Host(`reverb.app.localhost`)'     "reverb route merged into same block"
assert_contains "$out" 'ports: !reset []'                 "routed app w/o publishes resets ports"

# --- render: no mysql/mailpit records -> no such blocks (DB-less / mailpit-less projects) ---
out="$(render_sails_override app.localhost r-abc "@ laravel.test 80" "laravel.test 5507 5507")"
case "$out" in *"  mysql:"*|*"  mailpit:"*) assert_eq no yes "absent services must not render" ;;
  *) assert_eq ok ok "only listed services render (DB-less/mailpit-less)" ;; esac

# --- render: multiple publishes on the app (two vite servers) ---
pubs="laravel.test 5173 5173
laravel.test 5174 5174"
out="$(render_sails_override app.localhost r-abc "@ laravel.test 80" "$pubs")"
assert_contains "$out" '127.0.0.1:5173:5173'             "publishes first vite port"
assert_contains "$out" '127.0.0.1:5174:5174'             "publishes second vite port"

# --- sails_compose_ports + resolve_port_token off a real Sail-shaped base compose ---
tmp="$(mktemp -d)"
cat > "$tmp/compose.yaml" <<'EOF'
services:
    laravel.test:
        image: sail-8.2/app
        ports:
            - '${APP_PORT:-80}:80'
            - '${VITE_PORT:-5173}:${VITE_PORT:-5173}'
            - '${VITE_SITE_PORT:-5174}:${VITE_SITE_PORT:-5174}'
            - '${FORWARD_REVERB_PORT:-8080}:8080'
        environment:
            WWWUSER: '${WWWUSER}'
        depends_on:
            - mailpit
    mysql:
        image: mysql/mysql-server
        ports:
            - '${FORWARD_DB_PORT:-3306}:3306'
    redis:
        image: redis:alpine
        ports:
            - '${FORWARD_REDIS_PORT:-6379}:6379'
    mailpit:
        image: 'axllent/mailpit:latest'
        ports:
            - '${FORWARD_MAILPIT_PORT:-1025}:1025'
            - '${FORWARD_MAILPIT_DASHBOARD_PORT:-8025}:8025'
networks:
    sail: { driver: bridge }
EOF
out="$(sails_compose_ports "$tmp")"
assert_contains "$out" 'laravel.test ${APP_PORT:-80} 80'                     "parses app :80 publish"
assert_contains "$out" 'laravel.test ${VITE_PORT:-5173} ${VITE_PORT:-5173}'  "parses var:var publish"
assert_contains "$out" 'mysql ${FORWARD_DB_PORT:-3306} 3306'                 "parses mysql publish"
assert_contains "$out" 'redis ${FORWARD_REDIS_PORT:-6379} 6379'              "parses redis publish"
case "$out" in *WWWUSER*) assert_eq no yes "environment block must not leak into ports" ;;
  *) assert_eq ok ok "non-ports keys ignored" ;; esac

printf 'VITE_PORT=5507\n' > "$tmp/.env"
assert_eq "5507" "$(resolve_port_token '${VITE_PORT:-5173}' "$tmp/.env")"  "var resolves from .env"
assert_eq "5174" "$(resolve_port_token '${VITE_SITE_PORT:-5174}' "$tmp/.env")" "unset var falls to default"
assert_eq "9001" "$(resolve_port_token '9001' "$tmp/.env")"                "literal passes through"
assert_status 1 resolve_port_token '${NOPE}' "$tmp/.env"                   "unset var w/o default fails"

# --- sails_build_publishes: full auto off the same base (subshell isolates env overrides) ---
routes="@ laravel.test 80
reverb laravel.test 8080
mailpit mailpit 8025"
printf 'VITE_PORT=5507\nFORWARD_DB_PORT=33412\n' > "$tmp/.env"
pubs="$(
  SAILS_ROOTS="$tmp"
  _host_bound() { return 1; }
  sails_build_publishes "$tmp" laravel.test "$routes" ""
)"
case "$pubs" in *"laravel.test"*80*) assert_eq no yes "app :80 must be dropped from publishes" ;;
  *) assert_eq ok ok "app :80 dropped (Traefik owns HTTP)" ;; esac
assert_contains "$pubs" "laravel.test 5507 5507"      "app vite publish resolved from .env"
assert_contains "$pubs" "mysql 33412 3306"            "mysql publish resolved from .env"
case "$pubs" in *mailpit*) assert_eq no yes "routed mailpit must not publish" ;;
  *) assert_eq ok ok "routed service drops its publishes" ;; esac
# unset vars got allocated AND persisted
site="$(env_get "$tmp/.env" VITE_SITE_PORT)"
redis="$(env_get "$tmp/.env" FORWARD_REDIS_PORT)"
assert_eq "5174" "$site"                              "unset VITE_SITE_PORT allocated from default seed"
assert_eq "6379" "$redis"                             "unset FORWARD_REDIS_PORT allocated from default seed"
# var:var publish stays SYMMETRIC — container side re-resolved after allocation
assert_contains "$pubs" "laravel.test 5174 5174"      "allocated site-vite publish emitted symmetric"
assert_contains "$pubs" "redis 6379 6379"             "allocated redis publish emitted"
# a publish whose (svc, container-port) is routed is dropped — Sail's redundant reverb publish
case "$pubs" in *8080*) assert_eq no yes "routed reverb publish must be dropped" ;;
  *) assert_eq ok ok "routed (svc, container-port) publish dropped" ;; esac
assert_eq "" "$(env_get "$tmp/.env" FORWARD_REVERB_PORT)" "no port allocated for a routed publish"

# --- SAILS_PUBLISH replaces the app's derived publishes verbatim ---
pubs="$(
  SAILS_ROOTS="$tmp"
  _host_bound() { return 1; }
  sails_build_publishes "$tmp" laravel.test "$routes" "5173 5174"
)"
assert_contains "$pubs" "laravel.test 5173 5173"      "custom publish first port"
assert_contains "$pubs" "laravel.test 5174 5174"      "custom publish second port"
case "$pubs" in *"laravel.test 5507"*) assert_eq no yes "custom must replace derived app publishes" ;;
  *) assert_eq ok ok "derived app publishes replaced by SAILS_PUBLISH" ;; esac
assert_contains "$pubs" "mysql 33412 3306"            "non-app publishes still derived"

# --- generic allocation avoids ports reserved under ANY *_PORT key (cross-key uniqueness) ---
other="$(mktemp -d)"; mkdir -p "$other/proj"
printf 'VITE_PORT=6379\n' > "$other/proj/.env"
: > "$other/proj/compose.sails.yaml"
printf 'VITE_PORT=5507\nFORWARD_DB_PORT=33412\n' > "$tmp/.env"
pubs="$(
  SAILS_ROOTS="$other"
  _host_bound() { return 1; }
  sails_build_publishes "$tmp" laravel.test "$routes" ""
)"
assert_eq "6380" "$(env_get "$tmp/.env" FORWARD_REDIS_PORT)" "6379 held by another project's VITE_PORT -> next free"
rm -rf "$other"

# --- sails_has_service / sails_has_reverb detection ---
assert_status 0 sails_has_service "$tmp" laravel.test    "detects app service"
assert_status 0 sails_has_service "$tmp" mailpit         "detects mailpit service"
assert_status 1 sails_has_service "$tmp" reverb          "no reverb service in base"
rtmp="$(mktemp -d)"
printf 'APP_NAME=x\nREVERB_APP_ID=123\n' > "$rtmp/.env"
assert_status 0 sails_has_reverb "$rtmp"                 "detects reverb via REVERB_ key"
printf 'APP_NAME=x\nDB_CONNECTION=mysql\n' > "$rtmp/.env"
assert_status 1 sails_has_reverb "$rtmp"                 "no reverb when no REVERB_ key"
rm -rf "$rtmp"

# --- full-auto render merges onto the Sail-shaped base as valid Compose ---
printf 'VITE_PORT=5507\nFORWARD_DB_PORT=33412\n' > "$tmp/.env"
pubs="$(
  SAILS_ROOTS="$tmp"
  _host_bound() { return 1; }
  sails_build_publishes "$tmp" laravel.test "$routes" ""
)"
render_sails_override app.localhost app-localhost-abc123 "$routes" "$pubs" > "$tmp/compose.sails.yaml"
if command -v docker >/dev/null 2>&1 && ( cd "$tmp" && docker compose -f compose.yaml -f compose.sails.yaml config >/dev/null 2>&1 ); then
  assert_eq ok ok "full-auto override merges cleanly onto a Sail-shaped base"
else
  skip_test "docker compose config unavailable (full-auto merge check skipped)"
fi
rm -rf "$tmp"
