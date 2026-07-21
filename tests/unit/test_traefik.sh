# swt_url_host: strip scheme, path, and :port down to the bare host.
assert_eq "sc-international.localhost" "$(swt_url_host http://sc-international.localhost)"      "url_host strips scheme"
assert_eq "localhost"                  "$(swt_url_host http://localhost:8081)"                 "url_host strips :port"
assert_eq "a.b.localhost"              "$(swt_url_host https://a.b.localhost:80/path)"          "url_host strips path+port"
assert_eq ""                           "$(swt_url_host '')"                                     "url_host empty in empty out"

# swt_host_label: slug underscores -> DNS dashes.
assert_eq "payments-refactor" "$(swt_host_label payments_refactor)" "host_label underscores to dashes"
assert_eq "wt-2fix"           "$(swt_host_label wt_2fix)"           "host_label multiple underscores"

# swt_router_name: dashed host id, plus a host hash so distinct hostnames never collide on a router id.
rn="$(swt_router_name payments-refactor.sc-international.localhost)"
assert_eq "payments-refactor-sc-international-localhost" "${rn%-*}" "router_name dashes the host (prefix before hash)"
assert_eq "no" "$([[ "$(swt_router_name feat-x.sc.localhost)" == "$(swt_router_name feat.x.sc.localhost)" ]] && echo yes || echo no)" "router_name is collision-free across subdomain-nested hosts"

tt="$(mktemp -d)"

# Override with app + reverb Host rules; fewest-labels wins (app, not reverb.*).
mkdir -p "$tt/p"
cat > "$tt/p/compose.override.yaml" <<'EOF'
services:
  laravel.test:
    labels:
      - 'traefik.enable=true'
      - 'traefik.http.routers.sc.rule=Host(`sc-international.localhost`)'
      - 'traefik.http.routers.sc-reverb.rule=Host(`reverb.sc-international.localhost`)'
EOF
assert_eq "sc-international.localhost" "$(traefik_host_from_override "$tt/p")" "host_from_override picks app over reverb"

# base domain: APP_URL host is primary when it has a dot.
printf 'APP_URL=http://sc-international.localhost\n' > "$tt/p/.env"
assert_eq "sc-international.localhost" "$(traefik_base_domain "$tt/p")" "base_domain from APP_URL"

# base domain: porty localhost APP_URL falls back to the override Host rule.
printf 'APP_URL=http://localhost:8081\n' > "$tt/p/.env"
assert_eq "sc-international.localhost" "$(traefik_base_domain "$tt/p")" "base_domain falls back to override when APP_URL is porty"

# no override + porty APP_URL => status 1, empty.
mkdir -p "$tt/q"; printf 'APP_URL=http://localhost:8081\n' > "$tt/q/.env"
assert_status 1 traefik_base_domain "$tt/q"
assert_eq "" "$(traefik_base_domain "$tt/q" 2>/dev/null)" "base_domain empty when unresolvable"

rm -rf "$tt"

td="$(mktemp -d)"

# project_wants_traefik: needs BOTH enable + a Host rule.
mkdir -p "$td/yes"
cat > "$td/yes/compose.override.yaml" <<'EOF'
services:
  laravel.test:
    labels:
      - 'traefik.enable=true'
      - 'traefik.http.routers.x.rule=Host(`x.localhost`)'
EOF
assert_status 0 project_wants_traefik "$td/yes"

mkdir -p "$td/no"; printf 'services:\n  laravel.test:\n    image: nginx\n' > "$td/no/compose.override.yaml"
assert_status 1 project_wants_traefik "$td/no"

mkdir -p "$td/none"   # no override file at all
assert_status 1 project_wants_traefik "$td/none"

# Sails-adopted project: Traefik labels live in compose.sails.yaml, referenced from .env's
# COMPOSE_FILE (there is NO compose.override.yaml). Detection must follow COMPOSE_FILE.
# Regression for worktrees silently falling back to localhost:port ports mode.
mkdir -p "$td/sails"
printf 'services:\n  laravel.test:\n    image: nginx\n' > "$td/sails/docker-compose.yml"
cat > "$td/sails/compose.sails.yaml" <<'EOF'
services:
  laravel.test:
    labels:
      - 'traefik.enable=true'
      - 'traefik.http.routers.app.rule=Host(`app.localhost`)'
  mailpit:
    labels:
      - 'traefik.enable=true'
      - 'traefik.http.routers.app-mailpit.rule=Host(`mailpit.app.localhost`)'
EOF
printf 'COMPOSE_FILE=docker-compose.yml:compose.sails.yaml\n' > "$td/sails/.env"
# traefik_scan_files follows COMPOSE_FILE and lists the sails overlay.
assert_contains "$(traefik_scan_files "$td/sails")" "$td/sails/compose.sails.yaml" \
  "scan_files follows COMPOSE_FILE to compose.sails.yaml"
assert_status 0 project_wants_traefik "$td/sails"      # intent found in compose.sails.yaml
assert_eq "app.localhost" "$(traefik_host_from_override "$td/sails")" "host from sails overlay picks app over mailpit"

# COMPOSE_FILE with NO Traefik intent (plain sail): still no false positive.
mkdir -p "$td/sails-plain"
printf 'services:\n  laravel.test:\n    image: nginx\n' > "$td/sails-plain/docker-compose.yml"
printf 'COMPOSE_FILE=docker-compose.yml\n' > "$td/sails-plain/.env"
assert_status 1 project_wants_traefik "$td/sails-plain"

# traefik_decide: pure truth table.
assert_eq "native"        "$(traefik_decide yes yes)" "decide native"
assert_eq "fallback-warn" "$(traefik_decide yes no)"  "decide fallback"
assert_eq "ports"         "$(traefik_decide no yes)"  "decide ports (no intent)"
assert_eq "ports"         "$(traefik_decide no no)"   "decide ports (nothing)"

# traefik_mode: SWT_DISABLE_TRAEFIK forces ports even with full intent.
assert_eq "ports" "$(SWT_DISABLE_TRAEFIK=1 traefik_mode "$td/yes")" "disable knob forces ports"

# swt_pick_infra_network: with Traefik the main app is on BOTH proxy + infra nets; must skip
# the proxy net (and Docker built-ins) and return the infra net where mysql lives. Regression
# for the getaddrinfo-for-mysql failure when 'proxy' was picked as the worktree's sail network.
assert_eq "sc-international_sail" "$(printf 'proxy\nsc-international_sail\n' | swt_pick_infra_network proxy)" "pick_infra skips proxy net (order: proxy first)"
assert_eq "sc-international_sail" "$(printf 'sc-international_sail\nproxy\n' | swt_pick_infra_network proxy)" "pick_infra skips proxy net (order: infra first)"
assert_eq "app_sail" "$(printf 'bridge\napp_sail\n' | swt_pick_infra_network proxy)" "pick_infra skips docker built-ins"
assert_eq "app_sail" "$(printf 'edge\napp_sail\n' | swt_pick_infra_network edge)" "pick_infra honors a custom proxy net name"

rm -rf "$td"

cw="$(mktemp -d)"

# NATIVE: a Reverb + Sanctum project.
n="$cw/native.env"
printf 'APP_PORT=8200\nVITE_REVERB_HOST=old.localhost\nVITE_REVERB_PORT=9999\nSANCTUM_STATEFUL_DOMAINS=localhost\n' > "$n"
configure_worktree_urls "$n" native feat_x sc-international.localhost 8200 8092
assert_eq "http://feat-x.sc-international.localhost" "$(env_get "$n" APP_URL)"              "native APP_URL is the hostname"
assert_eq "reverb.feat-x.sc-international.localhost" "$(env_get "$n" VITE_REVERB_HOST)"      "native reverb points at traefik host"
assert_eq "80"   "$(env_get "$n" VITE_REVERB_PORT)"                                         "native reverb port 80"
assert_eq "http" "$(env_get "$n" VITE_REVERB_SCHEME)"                                       "native reverb scheme http"
assert_eq "8092" "$(env_get "$n" FORWARD_REVERB_PORT)"                                      "native still sets forward port (collision-avoid)"
assert_eq "localhost,feat-x.sc-international.localhost" "$(env_get "$n" SANCTUM_STATEFUL_DOMAINS)" "native appends host to sanctum"

# NATIVE: a project WITHOUT client reverb — don't invent VITE_REVERB_*.
n2="$cw/native2.env"
printf 'APP_PORT=8201\n' > "$n2"
configure_worktree_urls "$n2" native feat_y sc-international.localhost 8201 8093
assert_eq "http://feat-y.sc-international.localhost" "$(env_get "$n2" APP_URL)" "native APP_URL (no reverb)"
assert_eq "" "$(env_get "$n2" VITE_REVERB_HOST)"                               "no VITE_REVERB_HOST invented"

# PORTS: falls back to today's localhost:port behavior.
p="$cw/ports.env"
printf 'APP_PORT=8202\nVITE_REVERB_PORT=8080\nSANCTUM_STATEFUL_DOMAINS=localhost\n' > "$p"
configure_worktree_urls "$p" ports feat_z "" 8202 8094
assert_eq "http://localhost:8202" "$(env_get "$p" APP_URL)"            "ports APP_URL is localhost:port"
assert_eq "8094" "$(env_get "$p" FORWARD_REVERB_PORT)"                 "ports sets forward port via set_reverb_env"
assert_eq "8094" "$(env_get "$p" VITE_REVERB_PORT)"                    "ports rewrites VITE_REVERB_PORT to forward"
assert_eq "localhost,localhost:8202" "$(env_get "$p" SANCTUM_STATEFUL_DOMAINS)" "ports appends localhost:port to sanctum"

rm -rf "$cw"

wu="$(mktemp -d)"; mkdir -p "$wu/wt"
printf 'APP_URL=http://feat.sc-international.localhost\n' > "$wu/wt/.env"
assert_eq "http://feat.sc-international.localhost" "$(worktree_url "$wu/wt")" "worktree_url reads APP_URL"
rm -rf "$wu"
