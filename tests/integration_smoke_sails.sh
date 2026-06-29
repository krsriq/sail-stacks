#!/usr/bin/env bash
# Optional end-to-end smoke for sails. Requires Docker + a real Sail project path in
# SAILS_SMOKE_DIR. Skips cleanly otherwise. Not run by tests/run.sh.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/.." && pwd)"
sails="$root/bin/sails"

command -v docker >/dev/null || { echo "skip: docker unavailable"; exit 0; }
[[ -n "${SAILS_SMOKE_DIR:-}" && -d "$SAILS_SMOKE_DIR" ]] || { echo "skip: set SAILS_SMOKE_DIR to a throwaway Sail project"; exit 0; }

echo "== adopt =="; "$sails" adopt "$SAILS_SMOKE_DIR"
test -f "$SAILS_SMOKE_DIR/compose.sails.yaml" || { echo "FAIL: no marker"; exit 1; }
echo "== up -d =="; "$sails" up -d "$SAILS_SMOKE_DIR"
slug="$(cd "$SAILS_SMOKE_DIR" && basename "$PWD" | tr '_' '-')"
code="$(curl -s -o /dev/null -w '%{http_code}' -H "Host: ${slug}.localhost" http://127.0.0.1/ || true)"
echo "app HTTP: $code"
[[ "$code" != 000 && -n "$code" ]] || { echo "FAIL: app not reachable via Traefik"; exit 1; }
echo "== list =="; "$sails" list
echo "== release =="; "$sails" release "$SAILS_SMOKE_DIR"
grep -q '^COMPOSE_FILE=' "$SAILS_SMOKE_DIR/.env" && { echo "FAIL: COMPOSE_FILE not stripped"; exit 1; }
echo "PASS"
