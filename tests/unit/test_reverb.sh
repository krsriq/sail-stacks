tmp="$(mktemp -d)"

# A Reverb project (stock vars cloned from main, VITE_REVERB_PORT nested on REVERB_PORT).
f="$tmp/.env"
printf 'REVERB_SERVER_PORT=8080\nREVERB_PORT=8080\nREVERB_HOST=localhost\nVITE_REVERB_PORT=${REVERB_PORT}\n' > "$f"
set_reverb_env "$f" 8092
assert_eq 8092 "$(env_get "$f" FORWARD_REVERB_PORT)" "host-forward port set"
assert_eq 8092 "$(env_get "$f" VITE_REVERB_PORT)"    "browser port resolves to the forward, not 8080"
assert_eq 8080 "$(env_get "$f" REVERB_SERVER_PORT)"  "container bind unchanged"
assert_eq 8080 "$(env_get "$f" REVERB_PORT)"         "in-container publish unchanged"

# A project without client-side Reverb: don't invent VITE_REVERB_PORT.
g="$tmp/g.env"
printf 'APP_PORT=80\n' > "$g"
set_reverb_env "$g" 8092
assert_eq 8092 "$(env_get "$g" FORWARD_REVERB_PORT)" "forward port set (no vite reverb)"
assert_eq ''   "$(env_get "$g" VITE_REVERB_PORT)"    "VITE_REVERB_PORT not created when absent"

# warn_reverb_forward: warn on the legacy REVERB_SERVER_PORT forward, stay quiet otherwise.
legacy="$tmp/legacy"; mkdir -p "$legacy"
printf 'services:\n  laravel.test:\n    ports:\n      - "${REVERB_SERVER_PORT:-8080}:8080"\n' > "$legacy/compose.yaml"
assert_contains "$(warn_reverb_forward "$legacy" 2>&1 >/dev/null)" "FORWARD_REVERB_PORT" "warns on legacy reverb forward shape"

fwd="$tmp/forwarded"; mkdir -p "$fwd"
printf 'services:\n  laravel.test:\n    ports:\n      - "${FORWARD_REVERB_PORT:-8080}:8080"\n' > "$fwd/compose.yaml"
assert_eq '' "$(warn_reverb_forward "$fwd" 2>&1 >/dev/null)" "quiet when compose already uses FORWARD_REVERB_PORT"

none="$tmp/noreverb"; mkdir -p "$none"
printf 'services:\n  laravel.test:\n    ports:\n      - "${APP_PORT:-80}:80"\n' > "$none/compose.yaml"
assert_eq '' "$(warn_reverb_forward "$none" 2>&1 >/dev/null)" "quiet when project has no reverb forward"

rm -rf "$tmp"
