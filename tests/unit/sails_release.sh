rd="$(mktemp -d)"
# pre-adopt backup: APP_URL existed; COMPOSE_FILE/FORWARD_DB_PORT/VITE_PORT did NOT
cat > "$rd/.env.sails-backup" <<'EOF'
APP_URL=http://localhost
APP_KEY=base64:SECRET
DB_PASSWORD=hunter2
EOF
# current .env: adopted (sails keys present) + a legitimate user edit made afterwards
cat > "$rd/.env" <<'EOF'
APP_URL=http://gru-hub.localhost
APP_KEY=base64:SECRET
DB_PASSWORD=hunter2
FORWARD_DB_PORT=33412
VITE_PORT=5507
COMPOSE_FILE=compose.yaml:compose.sails.yaml
MAIL_MAILER=smtp
EOF

sails_revert_env "$rd"
env="$rd/.env"
assert_eq "http://localhost" "$(env_get "$env" APP_URL)"   "APP_URL restored to pre-adopt value"
assert_eq "" "$(env_get "$env" FORWARD_DB_PORT)"           "FORWARD_DB_PORT removed (absent pre-adopt)"
assert_eq "" "$(env_get "$env" VITE_PORT)"                 "VITE_PORT removed (absent pre-adopt)"
assert_eq "" "$(env_get "$env" COMPOSE_FILE)"             "COMPOSE_FILE removed -> plain sail works"
assert_eq "smtp" "$(env_get "$env" MAIL_MAILER)"          "intervening user edit preserved"

# backup missing: still strips COMPOSE_FILE (warns)
rd2="$(mktemp -d)"
printf 'COMPOSE_FILE=compose.yaml:compose.sails.yaml\nAPP_URL=http://x.localhost\n' > "$rd2/.env"
sails_revert_env "$rd2" 2>/dev/null
assert_eq "" "$(env_get "$rd2/.env" COMPOSE_FILE)"        "COMPOSE_FILE stripped even without backup"

# sails_gitignore_drop: removes a matching line, leaves others; and on a dir with NO
# .gitignore it must return 0 (a nonzero tail here aborts cmd_release mid-flow under set -e).
rd3="$(mktemp -d)"
printf 'compose.sails.yaml\n.env.sails-backup\nnode_modules\n' > "$rd3/.gitignore"
sails_gitignore_drop "$rd3" compose.sails.yaml
sails_gitignore_drop "$rd3" .env.sails-backup
gi3="$(cat "$rd3/.gitignore")"
assert_eq no "$([[ -n "$(grep -x 'compose.sails.yaml' "$rd3/.gitignore")" ]] && echo yes || echo no)" "drops the marker entry"
assert_eq "node_modules" "$gi3"                          "leaves unrelated gitignore lines intact"
rd4="$(mktemp -d)"   # no .gitignore at all
code=0; sails_gitignore_drop "$rd4" compose.sails.yaml || code=$?
assert_eq 0 "$code"                                      "drop on a dir without .gitignore returns 0"
rm -rf "$rd" "$rd2" "$rd3" "$rd4"
