rd="$(mktemp -d)"
: > "$rd/compose.yaml"   # so detect_compose_file finds a base
cat > "$rd/.env" <<'EOF'
APP_URL=http://localhost
APP_KEY=base64:SECRET
DB_PASSWORD=hunter2
VITE_REVERB_HOST=localhost
SANCTUM_STATEFUL_DOMAINS=localhost
EOF

# gitignore: idempotent, both generated files
sails_gitignore "$rd"; sails_gitignore "$rd"
gi="$(cat "$rd/.gitignore")"
assert_contains "$gi" "compose.sails.yaml"               "gitignores the marker"
assert_contains "$gi" ".env.sails-backup"                "gitignores the backup"
assert_eq 1 "$(grep -cxF 'compose.sails.yaml' "$rd/.gitignore")" "marker listed once (idempotent)"

# backup: write-once (a second call must NOT overwrite)
sails_backup_env "$rd"
assert_contains "$(cat "$rd/.env.sails-backup")" "APP_KEY=base64:SECRET" "backup captures secrets"
printf 'MUTATED=1\n' >> "$rd/.env"
sails_backup_env "$rd"
assert_eq no "$([[ -n "$(grep MUTATED "$rd/.env.sails-backup" 2>/dev/null)" ]] && echo yes || echo no)" \
  "backup is write-once (not overwritten)"

# compose_file_env
assert_eq "compose.yaml:compose.sails.yaml" "$(sails_compose_file_env "$rd")" "COMPOSE_FILE value"

# write_env: sails-owned keys, in-place (no COMPOSE_PROJECT_NAME / DB_DATABASE)
sails_write_env "$rd" gru_hub 33412 5507
env="$rd/.env"
assert_eq "http://gru-hub.localhost" "$(env_get "$env" APP_URL)"          "APP_URL -> hostname"
assert_eq 33412 "$(env_get "$env" FORWARD_DB_PORT)"                        "FORWARD_DB_PORT set"
assert_eq 5507  "$(env_get "$env" VITE_PORT)"                              "VITE_PORT set"
assert_eq "compose.yaml:compose.sails.yaml" "$(env_get "$env" COMPOSE_FILE)" "COMPOSE_FILE wired"
assert_eq "reverb.gru-hub.localhost" "$(env_get "$env" VITE_REVERB_HOST)"  "reverb host rewritten (project uses reverb)"
assert_eq 80 "$(env_get "$env" VITE_REVERB_PORT)"                          "reverb port -> 80"
assert_eq "localhost,gru-hub.localhost" "$(env_get "$env" SANCTUM_STATEFUL_DOMAINS)" "sanctum domain appended"
assert_eq "" "$(env_get "$env" COMPOSE_PROJECT_NAME)"                      "does NOT set COMPOSE_PROJECT_NAME"
assert_eq "" "$(env_get "$env" DB_DATABASE)"                              "does NOT set DB_DATABASE"
rm -rf "$rd"
