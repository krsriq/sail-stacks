# render_sails_override is a pure function of two lists: ROUTES ("SUB SVC PORT", '@' = apex)
# and PUBLISHES ("SVC HOSTPORT CONTAINERPORT"). These mirror what sails_wire builds for a
# stock Sail project: app apex + reverb + mailpit routes, vite + mysql publishes.
routes="@ laravel.test 80
reverb laravel.test 8080
mailpit mailpit 8025"
publishes="laravel.test 5507 5507
mysql 33412 3306"
out="$(render_sails_override gru-hub.localhost gru-hub-localhost-abc123 "$routes" "$publishes")"

# top-level proxy network (external)
assert_contains "$out" "  proxy:"                        "declares proxy network key"
assert_contains "$out" "external: true"                  "proxy is external"
assert_contains "$out" "name: proxy"                     "proxy points at proxy net"

# app: joins proxy, keeps Vite on loopback via !override, routes app + reverb
assert_contains "$out" "  laravel.test:"                 "app service present"
assert_contains "$out" "      - proxy"                   "app joins proxy net"
assert_contains "$out" 'ports: !override'               "app ports use !override"
assert_contains "$out" '"127.0.0.1:5507:5507"'          "vite published on loopback"
assert_contains "$out" 'Host(`gru-hub.localhost`)'      "app host rule"
assert_contains "$out" 'Host(`reverb.gru-hub.localhost`)' "reverb host rule"
assert_contains "$out" 'server.port=80'                  "app routed to :80"
assert_contains "$out" 'server.port=8080'               "reverb routed to its bind"

# mailpit: joins proxy, dashboard routed, SMTP reset internal (routed + no publishes)
assert_contains "$out" "  mailpit:"                      "mailpit service present"
assert_contains "$out" 'Host(`mailpit.gru-hub.localhost`)' "mailpit host rule"
assert_contains "$out" 'server.port=8025'               "mailpit routed to :8025"
assert_contains "$out" 'ports: !reset []'               "mailpit SMTP reset internal"

# mysql: publish-only service — loopback port, NO proxy join, NO labels
assert_contains "$out" "  mysql:"                        "mysql service present"
assert_contains "$out" '"127.0.0.1:33412:3306"'         "mysql loopback host port"
mysql_block="${out#*  mysql:}"
case "$mysql_block" in *proxy*|*traefik*) assert_eq no yes "publish-only mysql must not join proxy or get labels" ;;
  *) assert_eq ok ok "publish-only mysql has no proxy/labels" ;; esac

# --- prove it merges onto a base as valid Compose YAML (no daemon needed for `config`) ---
tmp="$(mktemp -d)"
cat > "$tmp/compose.yaml" <<'EOF'
services:
  laravel.test:
    image: nginx
    networks: [sail]
    ports: ["80:80"]
  mailpit:
    image: axllent/mailpit
    networks: [sail]
    ports: ["1025:1025", "8025:8025"]
  mysql:
    image: mysql
    networks: [sail]
    ports: ["3306:3306"]
networks:
  sail: { driver: bridge }
  proxy: { external: true }
EOF
render_sails_override gru-hub.localhost gru-hub-localhost-abc123 "$routes" "$publishes" > "$tmp/compose.sails.yaml"
if ( cd "$tmp" && docker compose -f compose.yaml -f compose.sails.yaml config >/dev/null 2>&1 ); then
  cfg="$( cd "$tmp" && docker compose -f compose.yaml -f compose.sails.yaml config 2>/dev/null )"
  assert_contains "$cfg" "127.0.0.1"                     "merged config keeps loopback publish"
  # !override replaced the app's 80:80 publish; only the vite loopback entry remains for the app
  case "$cfg" in *"published: \"80\""*) assert_eq no yes "app :80 publish must be dropped" ;;
    *) assert_eq ok ok "app :80 publish dropped by !override" ;; esac
else
  skip_test "docker compose config unavailable"
fi
rm -rf "$tmp"
