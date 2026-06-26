#!/usr/bin/env bash
# Opt-in end-to-end test. Requires Docker + a running Sail stack.
#   SWT_SMOKE=1 SWT_SMOKE_MAIN=/home/daniel/htdocs/sc-international bash tests/integration_smoke.sh
set -euo pipefail
[[ "${SWT_SMOKE:-0}" == 1 ]] || { echo "skipped (set SWT_SMOKE=1 to run)"; exit 0; }
main="${SWT_SMOKE_MAIN:?set SWT_SMOKE_MAIN to the main checkout}"
# Pin the tool to the same checkout we bring up below, regardless of the cwd the
# test is invoked from — otherwise main_checkout_dir falls back to `git worktree
# list` of the current repo and targets the wrong stack.
export SWT_MAIN_DIR="$main"
swt="$(cd "$(dirname "$0")/.." && pwd)/bin/sail-worktree"
b="swt-smoke-$$"
trap '"$swt" cleanup "$b" --force >/dev/null 2>&1 || true' EXIT

( cd "$main" && ./vendor/bin/sail up -d )
"$swt" create "$b" --fresh
# Derive the port from the tool itself — the on-disk dir uses the slug, not the raw branch.
port="$("$swt" ports | awk -v b="$b" '$1==b {print $2}')"
[[ -n "$port" ]] || { echo "FAIL: branch $b not found in ports output"; "$swt" cleanup "$b" --force; exit 1; }
code="$(curl -s -o /dev/null -w '%{http_code}' "http://localhost:$port" || true)"
"$swt" cleanup "$b" --force
[[ "$code" != "000" ]] || { echo "FAIL: app not reachable on $port"; exit 1; }
echo "SMOKE OK (http $code on $port)"
