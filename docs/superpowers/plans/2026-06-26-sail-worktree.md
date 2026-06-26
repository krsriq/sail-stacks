# sail-worktree Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a zero-dependency bash CLI (`sail-worktree`) that creates and tears down git worktrees for Laravel Sail projects, where each worktree runs only its app container against the main checkout's shared infra, plus a skill that points Claude at it.

**Architecture:** A single source-guarded bash script of small functions. Pure functions (slug, `.env` edit, port pick, name building, override rendering, compose-flag/file detection) are unit-tested with a plain-bash harness and no Docker. Docker/git-touching functions (network resolution, DB clone, container lifecycle) are exercised by an opt-in integration smoke test. Commands (`create`/`cleanup`/`list`/`ports`/`up`/`down`) glue the functions together.

**Tech Stack:** Bash 5, git, Docker Compose v2; coreutils (`sha1sum`, `sed`, `grep`, `tail`), `ss`. No bats, no PHP on the host (artisan runs in-container).

## Global Constraints

Copied verbatim from the spec; every task implicitly inherits these.

- **Zero runtime dependencies** beyond git, docker, bash, coreutils, `ss`. No bats; tests are plain bash. No host PHP — artisan/composer/npm run via `docker compose exec`.
- **Never modify the main checkout** (no edits to its compose file; only its `.env` is *read*, never written).
- **Single distributable file** `bin/sail-worktree`, source-guarded so tests can source it without running `main`.
- **Strict mode** `set -euo pipefail` in the executable path; every existence/lookup that can return non-zero is guarded (`if`/`|| true`), and `docker compose ps -q` callers test the *string*, not just `$?`.
- **Isolation model:** worktree app joins main's network by **redefining the app's existing network key as `external: true; name: <resolved-network>`** (never by adding a second network — service `networks` lists merge by *append*, verified on Compose v2.40.3). Infra isolated by `--no-deps` (tool paths) + `profiles: ["swt-disabled"]` (against bare `docker compose up`).
- **Ports:** bases `APP_PORT=8200`, `VITE_PORT=5274`, `REVERB_SERVER_PORT=8090`; a candidate must be absent from all `.env` files *and* not bound on the host.
- **DB:** MySQL/MariaDB only (error on `pgsql`); root account, password via `MYSQL_PWD` env (never on the command line); `mysqldump --single-transaction --no-tablespaces`; explicit `CREATE DATABASE` before the dump pipe; `set -o pipefail`; all identifiers backtick-quoted.
- **`.env` edits:** `sed` delimiter `|`, anchor `^KEY=`, replace **all** occurrences, newline-safe appends; copy main's `.env`, never write to main's.
- **Env vars (escape hatches):** `SWT_WORKTREE_DIR`, `SWT_APP_PORT_BASE`, `SWT_VITE_PORT_BASE`, `SWT_REVERB_PORT_BASE`, `SWT_APP_SERVICE` (default `laravel.test`), `SWT_COMPOSE_FILE`, `SWT_NETWORK`, `SWT_NETWORK_KEY` (default `sail`).
- **Generated override** filename `compose.sail-worktree.yaml`, always passed via explicit `-f`, and added to the worktree's `.gitignore`.
- **Container name pattern (verified):** `<slug>-laravel.test-1`; `docker ps --filter name=` is substring → confirm with `grep -xF`.
- **Skill** at `~/.claude/skills/sail-worktree/SKILL.md` (or project-local `.claude/skills/...`), frontmatter keys `name` + `description`.

**Spec reference:** `docs/superpowers/specs/2026-06-26-sail-worktree-design.md`.

---

## File Structure

- `bin/sail-worktree` — the single CLI script (all functions + `main` dispatch, source-guarded).
- `tests/lib.sh` — plain-bash assert harness (`assert_eq`, `assert_contains`, `assert_status`, counters).
- `tests/run.sh` — runner: sources `bin/sail-worktree` + each `tests/unit/*.sh`, prints summary, exits non-zero on any failure.
- `tests/unit/test_slug.sh`, `test_env.sh`, `test_ports.sh`, `test_detect.sh`, `test_dbname.sh`, `test_override.sh`, `test_cli.sh` — unit tests per function group.
- `tests/integration_smoke.sh` — opt-in (`SWT_SMOKE=1`), needs Docker + a running Sail stack; create→assert→cleanup.
- `skills/sail-worktree/SKILL.md` — the skill (source of truth; installed by copying to `~/.claude/skills/`).
- `README.md` — install + usage.
- `.gitignore` — ignores the reference checkouts (`laravel-worktrees/`, `sailor/`, `sc-international`) and editor dirs.

### Function inventory (names/signatures other tasks rely on)

```
swt_short_hash STR                         -> 6 hex chars
swt_slugify BRANCH                          -> raw slug [a-z0-9_], leading-digit -> wt_ prefix
swt_fit_slug SLUG MAXLEN BRANCH             -> slug, truncated+hashed if > MAXLEN
swt_db_name MAINDB SLUG BRANCH              -> "<maindb>_<finalslug>" within 64 chars
env_get FILE KEY                            -> value (last occurrence) or ""
env_set FILE KEY VALUE                      -> in-place replace-all or newline-safe append
next_free_port BASE USED...                 -> first port >= BASE not in USED list
detect_compose_file DIR                     -> base compose filename (honours SWT_COMPOSE_FILE)
detect_project_override DIR                 -> project override filename or "" (status 1 if none)
compose_flags DIR KIND(main|wt)            -> "-f base [-f projov] [-f compose.sail-worktree.yaml] "
render_override NETKEY NET APPSVC INFRA...  -> override YAML on stdout
```

---

## Task 1: Project scaffold, git init, test harness

**Files:**
- Create: `.gitignore`, `bin/sail-worktree`, `tests/lib.sh`, `tests/run.sh`
- Test: `tests/unit/test_smoke.sh`

**Interfaces:**
- Produces: the source-guard contract (sourcing `bin/sail-worktree` defines functions without running `main`); the harness API `assert_eq EXPECTED ACTUAL [msg]`, `assert_contains HAYSTACK NEEDLE [msg]`, `assert_status EXPECTED_CODE cmd...`.

- [ ] **Step 1: Initialize the repo and ignore reference checkouts**

```bash
cd /home/daniel/htdocs/worktrees-helper
git init -q
cat > .gitignore <<'EOF'
# Reference checkouts (not part of this project)
/laravel-worktrees/
/sailor/
/sc-international
# Editor / tooling
/.idea/
/.ai/
EOF
mkdir -p bin tests/unit
```

- [ ] **Step 2: Create the script skeleton with the source guard**

Create `bin/sail-worktree`:

```bash
#!/usr/bin/env bash
# sail-worktree — git worktrees for Laravel Sail that share the main stack's infra.
set -euo pipefail

SWT_VERSION="0.1.0"

# ---------- pure helpers (unit-tested, no Docker) ----------
# (functions added in later tasks)

# ---------- dispatch ----------
main() {
  echo "sail-worktree: not implemented yet" >&2
  return 1
}

# Source guard: when sourced by tests, define functions but don't run main.
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  main "$@"
fi
```

```bash
chmod +x bin/sail-worktree
```

- [ ] **Step 3: Write the test harness**

Create `tests/lib.sh`:

```bash
# Minimal plain-bash test harness. No external deps.
SWT_TESTS_RUN=0
SWT_TESTS_FAIL=0

_swt_report() { # status msg
  SWT_TESTS_RUN=$((SWT_TESTS_RUN+1))
  if [[ "$1" == ok ]]; then
    printf '  ok   %s\n' "$2"
  else
    SWT_TESTS_FAIL=$((SWT_TESTS_FAIL+1))
    printf '  FAIL %s\n' "$2"
  fi
}

assert_eq() { # expected actual [msg]
  local e="$1" a="$2" m="${3:-}"
  if [[ "$e" == "$a" ]]; then _swt_report ok "${m:-eq} ['$a']"
  else _swt_report fail "${m:-eq} expected='$e' actual='$a'"; fi
}

assert_contains() { # haystack needle [msg]
  local h="$1" n="$2" m="${3:-}"
  if [[ "$h" == *"$n"* ]]; then _swt_report ok "${m:-contains} ['$n']"
  else _swt_report fail "${m:-contains} '$n' not in '$h'"; fi
}

assert_status() { # expected_code cmd...
  local exp="$1"; shift
  local code=0
  "$@" >/dev/null 2>&1 || code=$?
  if [[ "$code" == "$exp" ]]; then _swt_report ok "status $exp: $*"
  else _swt_report fail "status expected=$exp actual=$code: $*"; fi
}
```

- [ ] **Step 4: Write the runner**

Create `tests/run.sh`:

```bash
#!/usr/bin/env bash
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/.." && pwd)"

source "$here/lib.sh"
# Source the script under test (source guard prevents main from running).
source "$root/bin/sail-worktree"

for t in "$here"/unit/test_*.sh; do
  [[ -e "$t" ]] || continue
  printf '\n# %s\n' "$(basename "$t")"
  source "$t"
done

printf '\n%d run, %d failed\n' "$SWT_TESTS_RUN" "$SWT_TESTS_FAIL"
[[ "$SWT_TESTS_FAIL" -eq 0 ]]
```

```bash
chmod +x tests/run.sh
```

- [ ] **Step 5: Write a smoke test proving sourcing works**

Create `tests/unit/test_smoke.sh`:

```bash
# The script sources cleanly and exposes its version without running main.
assert_eq "0.1.0" "$SWT_VERSION" "version constant is exposed on source"
```

- [ ] **Step 6: Run the suite — expect PASS**

Run: `bash tests/run.sh`
Expected: ends with `1 run, 0 failed` and exit code 0.

- [ ] **Step 7: Commit**

```bash
git add -A
git commit -m "chore: scaffold sail-worktree project, git init, test harness"
```

---

## Task 2: Slug normalization

**Files:**
- Modify: `bin/sail-worktree` (add `swt_short_hash`, `swt_slugify`)
- Test: `tests/unit/test_slug.sh`

**Interfaces:**
- Produces: `swt_short_hash STR` → 6 hex; `swt_slugify BRANCH` → `[a-z0-9_]+` slug, `wt_`-prefixed if it would start with a digit.

- [ ] **Step 1: Write the failing test**

Create `tests/unit/test_slug.sh`:

```bash
assert_eq "feature_foo_bar" "$(swt_slugify 'Feature/Foo-Bar')" "mixed case + slashes"
assert_eq "hotfix_123"      "$(swt_slugify 'hotfix/123')"      "trailing digits ok"
assert_eq "wt_2024_release" "$(swt_slugify '2024-release')"    "leading digit gets wt_ prefix"
assert_eq "a_b"             "$(swt_slugify '__a..b__')"        "collapse + trim underscores"
assert_eq 6 "${#swt_hash_out}" "hash is 6 chars (set below)"
```

Append the hash-length setup at the top of the same file (before the assert that uses it):

```bash
swt_hash_out="$(swt_short_hash 'some-branch-name')"
```

- [ ] **Step 2: Run — expect FAIL**

Run: `bash tests/run.sh`
Expected: FAIL lines for `swt_slugify` / `swt_short_hash` ("command not found" surfaced as failed asserts).

- [ ] **Step 3: Implement**

In `bin/sail-worktree`, under the pure-helpers section:

```bash
swt_short_hash() { # STR -> 6 hex
  printf '%s' "$1" | sha1sum | cut -c1-6
}

swt_slugify() { # BRANCH -> slug
  local s
  s="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]' \
        | sed -E 's/[^a-z0-9]+/_/g; s/^_+//; s/_+$//')"
  [[ -z "$s" ]] && s="wt"
  [[ "$s" =~ ^[0-9] ]] && s="wt_$s"
  printf '%s' "$s"
}
```

- [ ] **Step 4: Run — expect PASS**

Run: `bash tests/run.sh`
Expected: all slug asserts `ok`, `0 failed`.

- [ ] **Step 5: Commit**

```bash
git add bin/sail-worktree tests/unit/test_slug.sh
git commit -m "feat: slug normalization and short hash"
```

---

## Task 3: DB name builder with length cap

**Files:**
- Modify: `bin/sail-worktree` (add `swt_fit_slug`, `swt_db_name`)
- Test: `tests/unit/test_dbname.sh`

**Interfaces:**
- Consumes: `swt_short_hash`.
- Produces: `swt_fit_slug SLUG MAXLEN BRANCH` → slug truncated to MAXLEN (with `_<6hash>` suffix when truncated); `swt_db_name MAINDB SLUG BRANCH` → `<maindb>_<fitslug>`, always ≤ 64 chars.

- [ ] **Step 1: Write the failing test**

Create `tests/unit/test_dbname.sh`:

```bash
# Short slug: unchanged.
assert_eq "app_feature_x" "$(swt_db_name 'app' 'feature_x' 'feature/x')" "short name passthrough"

# Long slug: result stays within 64 chars and ends with a 6-hex hash.
long="$(swt_slugify 'this-is-a-really-really-really-long-feature-branch-name-indeed')"
db="$(swt_db_name 'someproductiondbname' "$long" 'this-is-a-really-really-really-long-feature-branch-name-indeed')"
assert_status 0 test "${#db}" -le 64
case "$db" in
  *_[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]) assert_eq ok ok "ends with 6-hex hash" ;;
  *) assert_eq "ends-with-hash" "$db" "ends with 6-hex hash" ;;
esac
```

- [ ] **Step 2: Run — expect FAIL**

Run: `bash tests/run.sh`
Expected: FAIL for `swt_db_name` not defined.

- [ ] **Step 3: Implement**

In `bin/sail-worktree`:

```bash
swt_fit_slug() { # SLUG MAXLEN BRANCH
  local slug="$1" max="$2" branch="$3"
  (( max < 8 )) && max=8
  if (( ${#slug} > max )); then
    local h keep
    h="$(swt_short_hash "$branch")"
    keep=$(( max - 7 ))            # room for "_" + 6 hex
    (( keep < 1 )) && keep=1
    slug="${slug:0:keep}_${h}"
  fi
  printf '%s' "$slug"
}

swt_db_name() { # MAINDB SLUG BRANCH
  local maindb="$1" slug="$2" branch="$3" max
  max=$(( 64 - ${#maindb} - 1 ))
  (( max > 40 )) && max=40
  printf '%s_%s' "$maindb" "$(swt_fit_slug "$slug" "$max" "$branch")"
}
```

- [ ] **Step 4: Run — expect PASS**

Run: `bash tests/run.sh`
Expected: db-name asserts `ok`.

- [ ] **Step 5: Commit**

```bash
git add bin/sail-worktree tests/unit/test_dbname.sh
git commit -m "feat: length-capped DB name with deterministic hash suffix"
```

---

## Task 4: `.env` get/set helpers

**Files:**
- Modify: `bin/sail-worktree` (add `env_get`, `env_set`)
- Test: `tests/unit/test_env.sh`

**Interfaces:**
- Produces: `env_get FILE KEY` → value of last matching `KEY=` line or empty; `env_set FILE KEY VALUE` → replace **all** `^KEY=` lines in place, or append newline-safely if absent.

- [ ] **Step 1: Write the failing test**

Create `tests/unit/test_env.sh`:

```bash
tmp="$(mktemp -d)"; f="$tmp/.env"
printf 'APP_PORT=80\nFORWARD_APP_PORT=8000\nAPP_URL=http://old\n' > "$f"

# replace existing, with a value containing slashes/colons
env_set "$f" APP_URL 'http://localhost:8200'
assert_eq 'http://localhost:8200' "$(env_get "$f" APP_URL)" "replace value with slashes"

# anchored: APP_PORT must not touch FORWARD_APP_PORT
env_set "$f" APP_PORT 8200
assert_eq '8200' "$(env_get "$f" APP_PORT)"        "APP_PORT replaced"
assert_eq '8000' "$(env_get "$f" FORWARD_APP_PORT)" "FORWARD_APP_PORT untouched"

# append a missing key
env_set "$f" REDIS_QUEUE myslug
assert_eq 'myslug' "$(env_get "$f" REDIS_QUEUE)" "append new key"

# newline-safe append onto a file WITHOUT a trailing newline
printf 'NO_NL=1' > "$f"
env_set "$f" SECOND two
assert_eq '1'   "$(env_get "$f" NO_NL)"  "first key intact after no-newline append"
assert_eq 'two' "$(env_get "$f" SECOND)" "second key appended on its own line"

rm -rf "$tmp"
```

- [ ] **Step 2: Run — expect FAIL**

Run: `bash tests/run.sh`
Expected: FAIL for `env_get`/`env_set` not defined.

- [ ] **Step 3: Implement**

In `bin/sail-worktree`:

```bash
env_get() { # FILE KEY
  local file="$1" key="$2"
  grep "^${key}=" "$file" 2>/dev/null | tail -n1 | cut -d= -f2- || true
}

env_set() { # FILE KEY VALUE
  local file="$1" key="$2" val="$3"
  if grep -q "^${key}=" "$file" 2>/dev/null; then
    local esc="$val"
    esc="${esc//\\/\\\\}"   # backslash first
    esc="${esc//&/\\&}"      # & is "whole match" in sed replacement
    esc="${esc//|/\\|}"      # our delimiter
    sed -i "s|^${key}=.*|${key}=${esc}|g" "$file"
  else
    # ensure trailing newline before appending (tail -c1 is empty iff file ends in \n)
    if [[ -s "$file" && -n "$(tail -c1 "$file")" ]]; then printf '\n' >> "$file"; fi
    printf '%s=%s\n' "$key" "$val" >> "$file"
  fi
}
```

- [ ] **Step 4: Run — expect PASS**

Run: `bash tests/run.sh`
Expected: env asserts `ok`.

- [ ] **Step 5: Commit**

```bash
git add bin/sail-worktree tests/unit/test_env.sh
git commit -m "feat: comment-preserving, newline-safe .env get/set"
```

---

## Task 5: Port allocation (pure)

**Files:**
- Modify: `bin/sail-worktree` (add `next_free_port`)
- Test: `tests/unit/test_ports.sh`

**Interfaces:**
- Produces: `next_free_port BASE USED...` → first integer ≥ BASE not present in the USED arguments. (Host-bound filtering is layered in the command, not here.)

- [ ] **Step 1: Write the failing test**

Create `tests/unit/test_ports.sh`:

```bash
assert_eq 8200 "$(next_free_port 8200)"                 "no used -> base"
assert_eq 8202 "$(next_free_port 8200 8200 8201)"       "skip consecutive used"
assert_eq 8201 "$(next_free_port 8200 8200 8202)"       "fill first gap"
assert_eq 5274 "$(next_free_port 5274 9999)"            "unrelated used ignored"
```

- [ ] **Step 2: Run — expect FAIL**

Run: `bash tests/run.sh`
Expected: FAIL for `next_free_port` not defined.

- [ ] **Step 3: Implement**

In `bin/sail-worktree`:

```bash
next_free_port() { # BASE USED...
  local base="$1"; shift || true
  local used=" $* " p="$base"
  while [[ "$used" == *" $p "* ]]; do p=$(( p + 1 )); done
  printf '%s' "$p"
}
```

- [ ] **Step 4: Run — expect PASS**

Run: `bash tests/run.sh`
Expected: port asserts `ok`.

- [ ] **Step 5: Commit**

```bash
git add bin/sail-worktree tests/unit/test_ports.sh
git commit -m "feat: pure next-free-port allocator"
```

---

## Task 6: Compose-file + project-override detection, flag assembly

**Files:**
- Modify: `bin/sail-worktree` (add `detect_compose_file`, `detect_project_override`, `compose_flags`)
- Test: `tests/unit/test_detect.sh`

**Interfaces:**
- Produces: `detect_compose_file DIR` (honours `SWT_COMPOSE_FILE`); `detect_project_override DIR` (empty + status 1 when none); `compose_flags DIR KIND` where KIND ∈ {main, wt}.

- [ ] **Step 1: Write the failing test**

Create `tests/unit/test_detect.sh`:

```bash
tmp="$(mktemp -d)"

# compose.yaml project, no project override
mkdir -p "$tmp/a"; : > "$tmp/a/compose.yaml"
assert_eq "compose.yaml" "$(detect_compose_file "$tmp/a")" "detect compose.yaml"
assert_status 1 detect_project_override "$tmp/a"
assert_eq "-f compose.yaml " "$(compose_flags "$tmp/a" main)" "main flags, no project override"
assert_eq "-f compose.yaml -f compose.sail-worktree.yaml " "$(compose_flags "$tmp/a" wt)" "wt flags add our override"

# docker-compose.yml project WITH its own override
mkdir -p "$tmp/b"; : > "$tmp/b/docker-compose.yml"; : > "$tmp/b/docker-compose.override.yml"
assert_eq "docker-compose.yml" "$(detect_compose_file "$tmp/b")" "detect docker-compose.yml"
assert_eq "docker-compose.override.yml" "$(detect_project_override "$tmp/b")" "detect project override"
assert_eq "-f docker-compose.yml -f docker-compose.override.yml -f compose.sail-worktree.yaml " \
  "$(compose_flags "$tmp/b" wt)" "wt flags keep project override, ours last"

# explicit override via env var
SWT_COMPOSE_FILE=custom.yml assert_eq "custom.yml" "$(SWT_COMPOSE_FILE=custom.yml detect_compose_file "$tmp/a")" "env override"

rm -rf "$tmp"
```

- [ ] **Step 2: Run — expect FAIL**

Run: `bash tests/run.sh`
Expected: FAIL for the three detection functions.

- [ ] **Step 3: Implement**

In `bin/sail-worktree`:

```bash
detect_compose_file() { # DIR
  local dir="$1" c
  if [[ -n "${SWT_COMPOSE_FILE:-}" ]]; then printf '%s' "$SWT_COMPOSE_FILE"; return 0; fi
  for c in compose.yaml compose.yml docker-compose.yml docker-compose.yaml; do
    [[ -f "$dir/$c" ]] && { printf '%s' "$c"; return 0; }
  done
  return 1
}

detect_project_override() { # DIR -> filename or "" (status 1)
  local dir="$1" c
  for c in compose.override.yaml compose.override.yml \
           docker-compose.override.yml docker-compose.override.yaml; do
    [[ -f "$dir/$c" ]] && { printf '%s' "$c"; return 0; }
  done
  return 1
}

compose_flags() { # DIR KIND(main|wt)
  local dir="$1" kind="$2" base ov
  base="$(detect_compose_file "$dir")"
  printf -- '-f %s ' "$base"
  if ov="$(detect_project_override "$dir")"; then printf -- '-f %s ' "$ov"; fi
  [[ "$kind" == wt ]] && printf -- '-f compose.sail-worktree.yaml '
  return 0
}
```

- [ ] **Step 4: Run — expect PASS**

Run: `bash tests/run.sh`
Expected: detection asserts `ok`.

- [ ] **Step 5: Commit**

```bash
git add bin/sail-worktree tests/unit/test_detect.sh
git commit -m "feat: compose-file/override detection and -f flag assembly"
```

---

## Task 7: Override-file rendering

**Files:**
- Modify: `bin/sail-worktree` (add `render_override`)
- Test: `tests/unit/test_override.sh`

**Interfaces:**
- Consumes: nothing.
- Produces: `render_override NETKEY NET APPSVC INFRA...` → the `compose.sail-worktree.yaml` body on stdout: top-level `networks.<NETKEY>` as external pointing at NET, and each INFRA service tagged `profiles: ["swt-disabled"]`.

- [ ] **Step 1: Write the failing test**

Create `tests/unit/test_override.sh`:

```bash
out="$(render_override sail sc-international_sail laravel.test mysql mailpit rustfs)"
assert_contains "$out" "networks:"                       "has networks block"
assert_contains "$out" "  sail:"                         "redefines the app network key"
assert_contains "$out" "external: true"                  "marks it external"
assert_contains "$out" "name: sc-international_sail"      "points at resolved network"
assert_contains "$out" "  mysql:"                         "disables mysql"
assert_contains "$out" "profiles: [\"swt-disabled\"]"   "uses swt-disabled profile"
assert_contains "$out" "  rustfs:"                        "disables rustfs"
# app service is NOT given a networks list (would append a second net)
case "$out" in *"  laravel.test:"*) assert_eq no yes "app service must not appear" ;; *) assert_eq ok ok "app service absent" ;; esac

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
( cd "$tmp" && docker compose -f compose.yaml -f compose.sail-worktree.yaml config >/dev/null 2>&1 ) \
  && assert_eq ok ok "merged override is valid compose config" \
  || assert_eq ok skip "compose config unavailable (skipped)"
rm -rf "$tmp"
```

- [ ] **Step 2: Run — expect FAIL**

Run: `bash tests/run.sh`
Expected: FAIL for `render_override` not defined.

- [ ] **Step 3: Implement**

In `bin/sail-worktree`:

```bash
render_override() { # NETKEY NET APPSVC INFRA...
  local netkey="$1" net="$2" _appsvc="$3"; shift 3
  printf 'networks:\n  %s:\n    external: true\n    name: %s\n' "$netkey" "$net"
  if (( $# > 0 )); then
    printf 'services:\n'
    local s
    for s in "$@"; do
      printf '  %s:\n    profiles: ["swt-disabled"]\n' "$s"
    done
  fi
}
```

- [ ] **Step 4: Run — expect PASS**

Run: `bash tests/run.sh`
Expected: override asserts `ok` (the compose-config assert passes or is skipped).

- [ ] **Step 5: Commit**

```bash
git add bin/sail-worktree tests/unit/test_override.sh
git commit -m "feat: render worktree compose override (external net + disabled infra)"
```

---

## Task 8: Discovery + Docker/DB/network seams

**Files:**
- Modify: `bin/sail-worktree` (add discovery + Docker-facing functions)
- Test: `tests/unit/test_discovery.sh` (git-based parts only; Docker parts covered by the smoke test in Task 13)

**Interfaces:**
- Consumes: `detect_compose_file`, `env_get`.
- Produces:
  - `main_checkout_dir` → path of the main worktree (first `git worktree list --porcelain` entry).
  - `list_worktree_paths` → newline list of all worktree paths.
  - `db_service` → DB service name from main's `.env` `DB_HOST` (default `mysql`).
  - `assert_mysql_engine` → returns non-zero with a clear message if `DB_CONNECTION` is `pgsql`.
  - `dc_main ARGS...` / `dc_wt DIR ARGS...` → run `docker compose` with the right `-f` flags and dir.
  - `resolve_network` → the running app container's external network name (honours `SWT_NETWORK`).
  - `db_exec_sql SQL` / `db_create NAME` / `db_drop NAME` / `db_clone SRC DST` — root MySQL ops against main.

- [ ] **Step 1: Write the failing test (git-based discovery)**

Create `tests/unit/test_discovery.sh`:

```bash
tmp="$(mktemp -d)"
( cd "$tmp" && git init -q && git -c user.email=t@t -c user.name=t commit -q --allow-empty -m init )
out="$( cd "$tmp" && main_checkout_dir )"
# main_checkout_dir resolves symlinks; compare resolved paths
assert_eq "$(cd "$tmp" && pwd -P)" "$out" "main checkout is the repo root"

# db_service defaults to mysql, honours DB_HOST
echo "DB_HOST=mariadb" > "$tmp/.env"
assert_eq "mariadb" "$(SWT_MAIN_DIR="$tmp" db_service)" "db service from DB_HOST"
rm "$tmp/.env"; : > "$tmp/.env"
assert_eq "mysql" "$(SWT_MAIN_DIR="$tmp" db_service)" "db service default mysql"

# engine guard rejects pgsql
echo "DB_CONNECTION=pgsql" > "$tmp/.env"
assert_status 1 env SWT_MAIN_DIR="$tmp" bash -c 'source bin/sail-worktree; assert_mysql_engine'
rm -rf "$tmp"
```

> Note: tests run from repo root, so `bin/sail-worktree` is a valid relative path.

- [ ] **Step 2: Run — expect FAIL**

Run: `bash tests/run.sh`
Expected: FAIL for the discovery functions.

- [ ] **Step 3: Implement**

In `bin/sail-worktree` (these honour `SWT_MAIN_DIR` so they're testable/overridable):

```bash
main_checkout_dir() {
  if [[ -n "${SWT_MAIN_DIR:-}" ]]; then ( cd "$SWT_MAIN_DIR" && pwd -P ); return; fi
  git worktree list --porcelain | awk '/^worktree /{print $2; exit}'
}

list_worktree_paths() {
  git worktree list --porcelain | awk '/^worktree /{print $2}'
}

_main_env() { printf '%s/.env' "$(main_checkout_dir)"; }

db_service() {
  local h; h="$(env_get "$(_main_env)" DB_HOST)"
  printf '%s' "${h:-mysql}"
}

assert_mysql_engine() {
  local c; c="$(env_get "$(_main_env)" DB_CONNECTION)"
  if [[ "$c" == pgsql ]]; then
    echo "sail-worktree: DB_CONNECTION=pgsql is not supported (MySQL/MariaDB only)." >&2
    return 1
  fi
  return 0
}

dc_main() { # ARGS...
  local d; d="$(main_checkout_dir)"
  ( cd "$d" && docker compose $(compose_flags "$d" main) "$@" )
}

dc_wt() { # DIR ARGS...
  local d="$1"; shift
  ( cd "$d" && docker compose $(compose_flags "$d" wt) "$@" )
}

resolve_network() {
  if [[ -n "${SWT_NETWORK:-}" ]]; then printf '%s' "$SWT_NETWORK"; return; fi
  local app="${SWT_APP_SERVICE:-laravel.test}" cid
  cid="$(dc_main ps -q "$app" 2>/dev/null || true)"
  [[ -z "$cid" ]] && { echo "sail-worktree: main app not running; run 'sail up -d' first." >&2; return 1; }
  docker inspect -f '{{range $k,$v := .NetworkSettings.Networks}}{{$k}}{{"\n"}}{{end}}' "$cid" \
    | grep -vxE 'bridge|host|none' | head -n1
}

_db_root_pw() { env_get "$(_main_env)" DB_PASSWORD; }

db_exec_sql() { # SQL
  local svc; svc="$(db_service)"
  dc_main exec -T -e MYSQL_PWD="$(_db_root_pw)" "$svc" mysql -uroot -e "$1"
}

db_create() { db_exec_sql "CREATE DATABASE \`$1\`;"; }       # NAME
db_drop()   { db_exec_sql "DROP DATABASE IF EXISTS \`$1\`;"; } # NAME

db_clone() { # SRC DST
  local svc pw; svc="$(db_service)"; pw="$(_db_root_pw)"
  set -o pipefail
  dc_main exec -T -e MYSQL_PWD="$pw" "$svc" \
      mysqldump -uroot --single-transaction --no-tablespaces "$1" \
    | dc_main exec -T -e MYSQL_PWD="$pw" "$svc" mysql -uroot "$2"
}
```

- [ ] **Step 4: Run — expect PASS (git-based asserts)**

Run: `bash tests/run.sh`
Expected: discovery asserts `ok`. (Docker-backed functions aren't called here; they're covered by Task 14's smoke test.)

- [ ] **Step 5: Commit**

```bash
git add bin/sail-worktree tests/unit/test_discovery.sh
git commit -m "feat: discovery + docker/db/network seams"
```

---

## Task 9: CLI dispatch, usage, version

**Files:**
- Modify: `bin/sail-worktree` (replace stub `main` with a real dispatcher + `usage`)
- Test: `tests/unit/test_cli.sh`

**Interfaces:**
- Consumes: all command functions (defined here as stubs that the next tasks fill in).
- Produces: `main ARGS...` dispatch; `usage` text; `--version`/`-V`; per-command `cmd_*` entry points.

- [ ] **Step 1: Write the failing test**

Create `tests/unit/test_cli.sh`:

```bash
# Run the script as a child process so `main` actually executes.
swt() { bash bin/sail-worktree "$@"; }

assert_contains "$(swt --version 2>&1)" "$SWT_VERSION" "--version prints version"
assert_contains "$(swt --help 2>&1)"    "Usage:"       "--help prints usage"
assert_contains "$(swt 2>&1 || true)"   "Usage:"       "no args prints usage"
assert_status 2 swt bogus-subcommand
assert_contains "$(swt create 2>&1 || true)" "branch"  "create without branch explains the arg"
```

- [ ] **Step 2: Run — expect FAIL**

Run: `bash tests/run.sh`
Expected: FAIL (stub `main` returns the "not implemented" message / wrong codes).

- [ ] **Step 3: Implement**

Replace the stub `main` in `bin/sail-worktree` with:

```bash
usage() {
  cat <<'EOF'
sail-worktree — git worktrees for Laravel Sail that share the main stack's infra.

Usage:
  sail-worktree create <branch> [--fresh] [--base <ref>] [--no-up]
  sail-worktree cleanup <branch> [--force] [--keep-db] [--delete-branch]
  sail-worktree list
  sail-worktree ports
  sail-worktree up <branch>
  sail-worktree down <branch>
  sail-worktree --help | --version

Env overrides: SWT_WORKTREE_DIR, SWT_APP_PORT_BASE (8200), SWT_VITE_PORT_BASE (5274),
  SWT_REVERB_PORT_BASE (8090), SWT_APP_SERVICE (laravel.test), SWT_COMPOSE_FILE,
  SWT_NETWORK, SWT_NETWORK_KEY (sail).
EOF
}

# Command stubs — implemented in later tasks.
cmd_create()  { echo "create requires a <branch> argument" >&2; return 2; }
cmd_cleanup() { echo "cleanup not implemented" >&2; return 1; }
cmd_list()    { echo "list not implemented" >&2; return 1; }
cmd_ports()   { echo "ports not implemented" >&2; return 1; }
cmd_up()      { echo "up not implemented" >&2; return 1; }
cmd_down()    { echo "down not implemented" >&2; return 1; }

main() {
  local sub="${1:-}"; [[ $# -gt 0 ]] && shift || true
  case "$sub" in
    ''|-h|--help)  usage; [[ "$sub" == '' ]] && return 1 || return 0 ;;
    -V|--version)  printf 'sail-worktree %s\n' "$SWT_VERSION"; return 0 ;;
    create|cleanup|list|ports|up|down) "cmd_$sub" "$@" ;;
    *) printf 'sail-worktree: unknown command "%s"\n\n' "$sub" >&2; usage >&2; return 2 ;;
  esac
}
```

- [ ] **Step 4: Run — expect PASS**

Run: `bash tests/run.sh`
Expected: CLI asserts `ok`. The `cmd_create` stub already prints `create requires a <branch>
argument` (Step 3 above), so the "create explains the arg" assert passes; Task 10 replaces the
stub with the real implementation.

- [ ] **Step 5: Commit**

```bash
git add bin/sail-worktree tests/unit/test_cli.sh
git commit -m "feat: CLI dispatch, usage, version"
```

---

## Task 10: `create` command

**Files:**
- Modify: `bin/sail-worktree` (implement `cmd_create` + helpers `worktree_dir`, `allocate_ports`, `write_worktree_env`, `gitignore_override`)
- Test: extend `tests/integration_smoke.sh` (Task 13); add a pure unit test for `worktree_dir` in `tests/unit/test_paths.sh`

**Interfaces:**
- Consumes: `swt_slugify`, `swt_db_name`, `env_get`, `env_set`, `next_free_port`, `render_override`, `resolve_network`, `db_create`, `db_clone`, `dc_wt`, `main_checkout_dir`, `db_service`, `assert_mysql_engine`.
- Produces: `worktree_dir SLUG` → target path; `cmd_create BRANCH [flags]`.

- [ ] **Step 1: Write the failing unit test for `worktree_dir`**

Create `tests/unit/test_paths.sh`:

```bash
# Default: sibling "<project>-trees/<slug>" next to the main checkout.
out="$(SWT_MAIN_DIR=/home/u/htdocs/myapp worktree_dir feature_x)"
assert_eq "/home/u/htdocs/myapp-trees/feature_x" "$out" "default sibling worktree dir"

# Override via SWT_WORKTREE_DIR
out="$(SWT_WORKTREE_DIR=/tmp/wts SWT_MAIN_DIR=/home/u/htdocs/myapp worktree_dir feature_x)"
assert_eq "/tmp/wts/feature_x" "$out" "SWT_WORKTREE_DIR override"
```

- [ ] **Step 2: Run — expect FAIL**

Run: `bash tests/run.sh`
Expected: FAIL for `worktree_dir` not defined.

- [ ] **Step 3: Implement `worktree_dir` and the create helpers**

In `bin/sail-worktree`:

```bash
worktree_dir() { # SLUG
  local slug="$1" base
  if [[ -n "${SWT_WORKTREE_DIR:-}" ]]; then base="$SWT_WORKTREE_DIR"
  else local m; m="$(main_checkout_dir)"; base="$(dirname "$m")/$(basename "$m")-trees"; fi
  printf '%s/%s' "$base" "$slug"
}

# Emit every checkout dir (main first) one per line — safe for paths with spaces.
_all_checkout_dirs() {
  main_checkout_dir
  local m; m="$(main_checkout_dir)"
  list_worktree_paths | grep -vxF "$m" || true
}

# Collect used ports for one key across main + all worktree .env files.
_used_ports() { # KEY
  local key="$1" p d
  while IFS= read -r d; do
    [[ -f "$d/.env" ]] || continue
    p="$(env_get "$d/.env" "$key")"; [[ -n "$p" ]] && printf '%s ' "$p"
  done < <(_all_checkout_dirs)
}

_host_bound() { # PORT -> 0 if bound
  ss -ltn 2>/dev/null | grep -q ":$1[[:space:]]"
}

allocate_port() { # KEY BASE
  local key="$1" base="$2" cand
  cand="$base"
  while :; do
    cand="$(next_free_port "$cand" $(_used_ports "$key"))"
    if _host_bound "$cand"; then cand=$(( cand + 1 )); continue; fi
    break
  done
  printf '%s' "$cand"
}

gitignore_override() { # WT_DIR
  local gi="$1/.gitignore"
  grep -qxF 'compose.sail-worktree.yaml' "$gi" 2>/dev/null \
    || printf '\ncompose.sail-worktree.yaml\n' >> "$gi"
}
```

- [ ] **Step 4: Run — expect PASS for `worktree_dir`**

Run: `bash tests/run.sh`
Expected: path asserts `ok`.

- [ ] **Step 5: Implement `cmd_create`**

Replace the `cmd_create` stub:

```bash
cmd_create() {
  local branch="" fresh=0 base="" no_up=0
  while [[ $# -gt 0 ]]; do case "$1" in
    --fresh) fresh=1;; --no-up) no_up=1;;
    --base) [[ $# -ge 2 ]] || { echo "create: --base needs a <ref>" >&2; return 2; }; base="$2"; shift;;
    -*) echo "create: unknown flag $1" >&2; return 2;;
    *) branch="$1";; esac; shift; done
  [[ -z "$branch" ]] && { echo "create requires a <branch> argument" >&2; return 2; }

  assert_mysql_engine
  local maindir slug wt net netkey maindb newdb appsvc
  maindir="$(main_checkout_dir)"
  appsvc="${SWT_APP_SERVICE:-laravel.test}"
  netkey="${SWT_NETWORK_KEY:-sail}"
  slug="$(swt_slugify "$branch")"
  maindb="$(env_get "$maindir/.env" DB_DATABASE)"
  newdb="$(swt_db_name "$maindb" "$slug" "$branch")"
  wt="$(worktree_dir "$slug")"

  # Pre-flight: ALL checks before ANY mutation (network, MySQL, path, and DB collisions).
  net="$(resolve_network)" || return 1
  db_exec_sql "SELECT 1;" >/dev/null 2>&1 || { echo "create: MySQL unreachable (is 'sail up -d' running?)" >&2; return 1; }
  [[ -e "$wt" ]] && { echo "create: $wt already exists — cleanup first." >&2; return 1; }
  # DB collision must be caught here, not at db_create after the worktree/.env exist.
  if db_exec_sql "SELECT SCHEMA_NAME FROM information_schema.SCHEMATA WHERE SCHEMA_NAME='$newdb';" 2>/dev/null | grep -qxF "$newdb"; then
    echo "create: database '$newdb' already exists — cleanup first (or pick another branch)." >&2; return 1
  fi
  local exists=0
  git -C "$maindir" show-ref --verify --quiet "refs/heads/$branch" && exists=1 || true

  # From here on we mutate. Any failure prints the recovery command (cleared on success).
  trap 'echo "create failed mid-flow. To recover: sail-worktree cleanup '"$branch"' --force" >&2' ERR

  echo "==> creating worktree $wt (branch $branch)"
  if [[ "$exists" == 1 ]]; then git -C "$maindir" worktree add "$wt" "$branch"
  else git -C "$maindir" worktree add -b "$branch" "$wt" "${base:-HEAD}"; fi

  cp "$maindir/.env" "$wt/.env"
  local app_port vite_port reverb_port
  app_port="$(allocate_port APP_PORT "${SWT_APP_PORT_BASE:-8200}")"
  vite_port="$(allocate_port VITE_PORT "${SWT_VITE_PORT_BASE:-5274}")"
  reverb_port="$(allocate_port REVERB_SERVER_PORT "${SWT_REVERB_PORT_BASE:-8090}")"
  env_set "$wt/.env" COMPOSE_PROJECT_NAME "$slug"
  env_set "$wt/.env" APP_PORT "$app_port"
  env_set "$wt/.env" VITE_PORT "$vite_port"
  env_set "$wt/.env" REVERB_SERVER_PORT "$reverb_port"
  env_set "$wt/.env" APP_URL "http://localhost:$app_port"
  env_set "$wt/.env" DB_DATABASE "$newdb"
  env_set "$wt/.env" REDIS_PREFIX "${slug}_"
  env_set "$wt/.env" CACHE_PREFIX "$slug"
  env_set "$wt/.env" REDIS_QUEUE "$slug"
  # Conditional: only adjust Sanctum if the project uses it.
  if [[ -n "$(env_get "$wt/.env" SANCTUM_STATEFUL_DOMAINS)" ]]; then
    env_set "$wt/.env" SANCTUM_STATEFUL_DOMAINS \
      "$(env_get "$wt/.env" SANCTUM_STATEFUL_DOMAINS),localhost:$app_port"
  fi

  echo "==> copying vendor/ and node_modules/"
  cp -a "$maindir/vendor" "$wt/vendor" 2>/dev/null || true
  cp -a "$maindir/node_modules" "$wt/node_modules" 2>/dev/null || true
  mkdir -p "$wt"/storage/framework/{cache,sessions,views} "$wt"/storage/logs "$wt"/bootstrap/cache

  echo "==> creating database $newdb"
  db_create "$newdb"
  if [[ "$fresh" == 0 ]]; then echo "==> cloning data from $maindb"; db_clone "$maindb" "$newdb"; fi

  # Worktree override: external network + disabled infra.
  local infra; infra="$(dc_main config --services 2>/dev/null | grep -vxF "$appsvc" || true)"
  render_override "$netkey" "$net" "$appsvc" $infra > "$wt/compose.sail-worktree.yaml"
  gitignore_override "$wt"

  if [[ "$no_up" == 1 ]]; then
    trap - ERR
    echo "Worktree created (not started). To finish:"
    echo "  sail-worktree up $branch"
    # cmd_up does not migrate, so for --fresh print the EXACT manual command.
    [[ "$fresh" == 1 ]] && echo "  docker compose $(compose_flags "$wt" wt)exec $appsvc php artisan migrate"
    return 0
  fi

  echo "==> starting app container"
  dc_wt "$wt" up -d --no-deps "$appsvc"
  _wait_app_ready "$wt" "$appsvc"
  [[ "$fresh" == 1 ]] && dc_wt "$wt" exec "$appsvc" php artisan migrate --force
  trap - ERR
  echo ""
  echo "Ready:  http://localhost:$app_port"
  echo "Front end:  docker compose $(compose_flags "$wt" wt)exec $appsvc npm run dev"
}

_wait_app_ready() { # WT_DIR APPSVC
  local wt="$1" app="$2" i
  for i in $(seq 1 30); do
    dc_wt "$wt" exec "$app" php artisan --version >/dev/null 2>&1 && return 0
    sleep 1
  done
  echo "warning: app container not ready after 30s" >&2
}
```

> **Trap placement (already in the code above):** the `trap … ERR` is installed *after* all
> pre-flight checks pass and *immediately before the first mutation* (`git worktree add`) — so a
> pre-flight failure (where nothing was created) never prints a misleading cleanup hint. It is
> cleared with `trap - ERR` on **every** success path, including the `--no-up` early return.
> Do not move it earlier or forget either clear.

- [ ] **Step 6: Manual verification (Docker required)**

Run against the real stack (main must be `sail up -d`):

```bash
cd /home/daniel/htdocs/sc-international && ./vendor/bin/sail up -d
/home/daniel/htdocs/worktrees-helper/bin/sail-worktree create swt-test-feature --fresh
```

Expected: prints `Ready: http://localhost:8200` (or next free); `docker ps` shows `swt-test-feature-laravel.test-1`; `curl -sf -o /dev/null -w '%{http_code}' http://localhost:8200` returns a non-000 HTTP status. Leave it running for Task 11.

- [ ] **Step 7: Commit**

```bash
git add bin/sail-worktree tests/unit/test_paths.sh
git commit -m "feat: create command (worktree + env + db + override + up)"
```

---

## Task 11: `cleanup` command

**Files:**
- Modify: `bin/sail-worktree` (implement `cmd_cleanup`, `find_worktree_for_branch`)
- Test: covered by integration smoke (Task 13); add `tests/unit/test_branchpath.sh` for the pure resolver

**Interfaces:**
- Consumes: `list_worktree_paths`, `env_get`, `dc_wt`, `db_drop`, `main_checkout_dir`, `swt_slugify`, `db_service`.
- Produces: `find_worktree_for_branch BRANCH` → path or status 1; `cmd_cleanup BRANCH [flags]`.

- [ ] **Step 1: Write the failing test for the resolver**

Create `tests/unit/test_branchpath.sh`:

```bash
tmp="$(mktemp -d)"
( cd "$tmp" && git init -q && git -c user.email=t@t -c user.name=t commit -q --allow-empty -m init )
( cd "$tmp" && git worktree add -q "$tmp/wt-feat" -b feat >/dev/null 2>&1 )
out="$(cd "$tmp" && find_worktree_for_branch feat)"
assert_eq "$(cd "$tmp/wt-feat" && pwd -P)" "$(cd "$out" && pwd -P)" "resolve branch -> worktree path"
assert_status 1 bash -c "cd '$tmp'; source bin/sail-worktree; find_worktree_for_branch nope"
rm -rf "$tmp"
```

> The test changes into `$tmp`, but `bin/sail-worktree` is referenced relative to the repo. Use an absolute path: replace `source bin/sail-worktree` with `source '$PWD_AT_TEST/bin/sail-worktree'` by capturing repo root first. Concretely, prepend `root="$(pwd -P)"` in `tests/run.sh` is already available as `$root`; pass it: `assert_status 1 bash -c "cd '$tmp'; source '$root/bin/sail-worktree'; find_worktree_for_branch nope"`.

- [ ] **Step 2: Run — expect FAIL**

Run: `bash tests/run.sh`
Expected: FAIL for `find_worktree_for_branch`.

- [ ] **Step 3: Implement**

In `bin/sail-worktree`:

```bash
find_worktree_for_branch() { # BRANCH -> path
  local branch="$1" line path br
  while IFS= read -r line; do
    case "$line" in
      worktree\ *) path="${line#worktree }" ;;
      branch\ *)   br="${line#branch refs/heads/}"
                   [[ "$br" == "$branch" ]] && { printf '%s' "$path"; return 0; } ;;
    esac
  done < <(git worktree list --porcelain)
  return 1
}

cmd_cleanup() {
  local branch="" force=0 keep_db=0 del_branch=0
  while [[ $# -gt 0 ]]; do case "$1" in
    --force) force=1;; --keep-db) keep_db=1;; --delete-branch) del_branch=1;;
    -*) echo "cleanup: unknown flag $1" >&2; return 2;;
    *) branch="$1";; esac; shift; done
  [[ -z "$branch" ]] && { echo "cleanup requires a <branch> argument" >&2; return 2; }

  local wt; wt="$(find_worktree_for_branch "$branch")" || { echo "cleanup: no worktree for branch $branch" >&2; return 1; }

  # Only uncommitted changes block (branch is kept by default).
  if [[ "$force" == 0 ]] && [[ -n "$(git -C "$wt" status --porcelain)" ]]; then
    echo "cleanup: $wt has uncommitted changes. Commit them or pass --force." >&2
    git -C "$wt" status --short >&2
    return 1
  fi

  local slug; slug="$(swt_slugify "$branch")"
  if [[ -f "$wt/compose.sail-worktree.yaml" ]]; then dc_wt "$wt" down --remove-orphans || true
  else docker rm -f "${slug}-${SWT_APP_SERVICE:-laravel.test}-1" >/dev/null 2>&1 || true; fi

  if [[ "$keep_db" == 0 ]]; then
    local newdb; newdb="$(env_get "$wt/.env" DB_DATABASE)"
    [[ -n "$newdb" ]] && { db_drop "$newdb" || echo "warning: could not drop DB $newdb (MySQL unreachable?)" >&2; }
  fi

  if [[ "$force" == 1 ]]; then git -C "$wt" worktree remove --force "$wt" 2>/dev/null || git worktree remove --force "$wt"
  else git -C "$(main_checkout_dir)" worktree remove "$wt"; fi

  if [[ "$del_branch" == 1 ]]; then
    if [[ "$force" == 1 ]]; then git -C "$(main_checkout_dir)" branch -D "$branch"
    else git -C "$(main_checkout_dir)" branch -d "$branch"; fi
  fi
  echo "cleaned up $branch"
}
```

- [ ] **Step 4: Run — expect PASS (resolver test)**

Run: `bash tests/run.sh`
Expected: branchpath asserts `ok`.

- [ ] **Step 5: Manual verification (Docker required)**

```bash
/home/daniel/htdocs/worktrees-helper/bin/sail-worktree cleanup swt-test-feature
```

Expected: container `swt-test-feature-laravel.test-1` gone (`docker ps -a` no match), DB dropped (`docker compose exec mysql mysql -uroot -p"$DB_PASSWORD" -e 'SHOW DATABASES' | grep -c swt_test_feature` → 0), worktree dir removed.

- [ ] **Step 6: Commit**

```bash
git add bin/sail-worktree tests/unit/test_branchpath.sh
git commit -m "feat: cleanup command (conservative teardown)"
```

---

## Task 12: `list`, `ports`, `up`, `down`

**Files:**
- Modify: `bin/sail-worktree` (implement `cmd_list`, `cmd_ports`, `cmd_up`, `cmd_down`)
- Test: manual (Docker); the parsing path reuses already-tested helpers.

**Interfaces:**
- Consumes: `list_worktree_paths`, `main_checkout_dir`, `env_get`, `find_worktree_for_branch`, `dc_wt`, `swt_slugify`.
- Produces: `cmd_list`, `cmd_ports`, `cmd_up BRANCH`, `cmd_down BRANCH`.

- [ ] **Step 1: Implement the four commands**

In `bin/sail-worktree`:

```bash
_running() { # SLUG -> "running"|"stopped"
  local name="${1}-${SWT_APP_SERVICE:-laravel.test}-1"
  if docker ps --filter "name=${1}-${SWT_APP_SERVICE:-laravel.test}" --format '{{.Names}}' \
       | grep -qxF "$name"; then echo running; else echo stopped; fi
}

cmd_list() {
  local main; main="$(main_checkout_dir)"
  printf '%-22s %-30s %-8s %-28s %-8s\n' BRANCH DIR APP_PORT DB STATUS
  printf '%-22s %-30s %-8s %-28s %-8s\n' '(main)' "$main" "-" "$(env_get "$main/.env" DB_DATABASE)" '-'
  local d slug branch
  while IFS= read -r d; do
    [[ "$d" == "$main" ]] && continue
    [[ -f "$d/compose.sail-worktree.yaml" ]] || continue
    slug="$(env_get "$d/.env" COMPOSE_PROJECT_NAME)"
    branch="$(git -C "$d" rev-parse --abbrev-ref HEAD 2>/dev/null || echo '?')"
    printf '%-22s %-30s %-8s %-28s %-8s\n' "$branch" "$d" \
      "$(env_get "$d/.env" APP_PORT)" "$(env_get "$d/.env" DB_DATABASE)" "$(_running "$slug")"
  done < <(list_worktree_paths)
}

cmd_ports() {
  printf '%-22s %-9s %-9s %-9s\n' BRANCH APP VITE REVERB
  local d slug branch
  while IFS= read -r d; do
    [[ -f "$d/compose.sail-worktree.yaml" ]] || continue
    branch="$(git -C "$d" rev-parse --abbrev-ref HEAD 2>/dev/null || echo '?')"
    printf '%-22s %-9s %-9s %-9s\n' "$branch" \
      "$(env_get "$d/.env" APP_PORT)" "$(env_get "$d/.env" VITE_PORT)" \
      "$(env_get "$d/.env" REVERB_SERVER_PORT)"
  done < <(list_worktree_paths)
}

cmd_up() {
  local branch="${1:-}"; [[ -z "$branch" ]] && { echo "up requires a <branch>" >&2; return 2; }
  local wt; wt="$(find_worktree_for_branch "$branch")" || { echo "up: no worktree for $branch" >&2; return 1; }
  dc_wt "$wt" up -d --no-deps "${SWT_APP_SERVICE:-laravel.test}"
  _wait_app_ready "$wt" "${SWT_APP_SERVICE:-laravel.test}"
  echo "up: http://localhost:$(env_get "$wt/.env" APP_PORT)"
}

cmd_down() {
  local branch="${1:-}"; [[ -z "$branch" ]] && { echo "down requires a <branch>" >&2; return 2; }
  local wt; wt="$(find_worktree_for_branch "$branch")" || { echo "down: no worktree for $branch" >&2; return 1; }
  dc_wt "$wt" down
  echo "down: $branch"
}
```

- [ ] **Step 2: Manual verification (Docker required)**

```bash
swt=/home/daniel/htdocs/worktrees-helper/bin/sail-worktree
$swt create swt-list-demo --fresh
$swt list    # shows (main) + swt-list-demo running
$swt ports   # shows allocated app/vite/reverb ports
$swt down swt-list-demo && $swt list   # status now 'stopped'
$swt up   swt-list-demo && $swt list   # status back to 'running'
$swt cleanup swt-list-demo
```

Expected: `list`/`ports` tables render; status flips stopped/running correctly; cleanup removes it.

- [ ] **Step 3: Commit**

```bash
git add bin/sail-worktree
git commit -m "feat: list, ports, up, down commands"
```

---

## Task 13: README + opt-in integration smoke test

**Files:**
- Create: `README.md`, `tests/integration_smoke.sh`

**Interfaces:** none (documentation + end-to-end check).

- [ ] **Step 1: Write the README**

Create `README.md` with: what it does (one paragraph), the shared-infra diagram, install (`ln -s "$PWD/bin/sail-worktree" ~/.local/bin/sail-worktree`), the command table, the env-var table, and a short "Operational notes" section copied/condensed from the spec (main-stack restart → `up` reconnects; run `npm run dev` for the frontend; queues/Reverb/scheduler are manual; shared rustfs/APP_KEY caveats). Keep it under ~120 lines.

- [ ] **Step 2: Write the opt-in smoke test**

Create `tests/integration_smoke.sh`:

```bash
#!/usr/bin/env bash
# Opt-in end-to-end test. Requires Docker + a running Sail stack.
#   SWT_SMOKE=1 SWT_SMOKE_MAIN=/home/daniel/htdocs/sc-international bash tests/integration_smoke.sh
set -euo pipefail
[[ "${SWT_SMOKE:-0}" == 1 ]] || { echo "skipped (set SWT_SMOKE=1 to run)"; exit 0; }
main="${SWT_SMOKE_MAIN:?set SWT_SMOKE_MAIN to the main checkout}"
swt="$(cd "$(dirname "$0")/.." && pwd)/bin/sail-worktree"
b="swt-smoke-$$"

( cd "$main" && ./vendor/bin/sail up -d )
"$swt" create "$b" --fresh
# Derive the port from the tool itself — the on-disk dir uses the slug, not the raw branch.
port="$("$swt" ports | awk -v b="$b" '$1==b {print $2}')"
[[ -n "$port" ]] || { echo "FAIL: branch $b not found in ports output"; "$swt" cleanup "$b" --force; exit 1; }
code="$(curl -s -o /dev/null -w '%{http_code}' "http://localhost:$port" || true)"
"$swt" cleanup "$b" --force
[[ "$code" != "000" ]] || { echo "FAIL: app not reachable on $port"; exit 1; }
echo "SMOKE OK (http $code on $port)"
```

```bash
chmod +x tests/integration_smoke.sh
```

- [ ] **Step 3: Run the smoke test once for real (Docker required)**

Run: `SWT_SMOKE=1 SWT_SMOKE_MAIN=/home/daniel/htdocs/sc-international bash tests/integration_smoke.sh`
Expected: `SMOKE OK (http <code> on <port>)`, and afterward `docker ps -a` shows no `swt-smoke-*` container.

- [ ] **Step 4: Commit**

```bash
git add README.md tests/integration_smoke.sh
git commit -m "docs: README; test: opt-in integration smoke test"
```

---

## Task 14: The skill

**Files:**
- Create: `skills/sail-worktree/SKILL.md`

**Interfaces:** none.

- [ ] **Step 1: Write the skill file**

Create `skills/sail-worktree/SKILL.md`:

```markdown
---
name: sail-worktree
description: Use when starting isolated branch or feature work in a Laravel Sail (Docker) project — creates and tears down git worktrees that reuse the main stack's infra (MySQL/Redis/Mailpit) instead of booting a second stack. Use instead of raw `git worktree`. Triggers on "work on this in a worktree", "isolated branch", parallel feature work in a Sail repo.
---

# sail-worktree

For Laravel Sail projects, never set up worktrees by hand (`git worktree` + a second
`sail up`) — that causes the port conflicts and wasted setup this tool exists to avoid.
Use the `sail-worktree` CLI.

## When this applies
The repo is a Sail project (a base compose file defines a `laravel.test` / `sail-*` service)
**and** the task wants an isolated branch environment.

## Commands
- New isolated work: `sail-worktree create <branch>` (add `--fresh` for an empty migrated DB
  instead of a clone of main's data; `--no-up` to set up without starting).
- Inspect: `sail-worktree list` / `sail-worktree ports`.
- Park / resume: `sail-worktree down <branch>` / `sail-worktree up <branch>`.
- Done: `sail-worktree cleanup <branch>` (NEVER `git worktree remove` by hand).

## If something fails
- "main app not running" / "MySQL unreachable": run `sail up -d` in the main checkout, retry.
- Mid-flow failure: run the exact `sail-worktree cleanup <branch> --force` command it printed,
  then retry. Do not fall back to hand-rolled `git worktree` + a second full stack.
- After the user runs `sail down && sail up -d` on main: run `sail-worktree up <branch>` to
  reconnect the worktree to the recreated network.

## Relay to the user
Surface the printed app URL, and the `npm run dev` reminder (the frontend needs Vite running
in the worktree). Queue workers, the scheduler, and Reverb are not started automatically.

## Example
```
$ sail-worktree create payments-refactor
==> creating worktree .../myapp-trees/payments_refactor (branch payments-refactor)
==> cloning data from myapp
==> starting app container
Ready:  http://localhost:8200
Front end:  docker compose -f compose.yaml -f compose.sail-worktree.yaml exec laravel.test npm run dev
```
```

- [ ] **Step 2: Verify frontmatter parses and install path is documented**

Run: `head -3 skills/sail-worktree/SKILL.md`
Expected: a `---` line, `name: sail-worktree`, and the `description:` line. Confirm the README's install step also covers copying the skill: `cp -r skills/sail-worktree ~/.claude/skills/`.

- [ ] **Step 3: Commit**

```bash
git add skills/sail-worktree/SKILL.md
git commit -m "feat: sail-worktree skill"
```

---

## Task 15: Full suite + final review

**Files:** none (verification).

- [ ] **Step 1: Run the complete unit suite**

Run: `bash tests/run.sh`
Expected: ends with `N run, 0 failed`, exit 0.

- [ ] **Step 2: Run shellcheck if available (advisory)**

Run: `command -v shellcheck && shellcheck bin/sail-worktree || echo "shellcheck not installed (skip)"`
Expected: no errors, or skipped. Fix any error-level findings (warnings are advisory).

- [ ] **Step 3: Re-run the integration smoke test**

Run: `SWT_SMOKE=1 SWT_SMOKE_MAIN=/home/daniel/htdocs/sc-international bash tests/integration_smoke.sh`
Expected: `SMOKE OK`.

- [ ] **Step 4: Commit any fixes**

```bash
git add -A && git commit -m "chore: final lint/test pass" || echo "nothing to commit"
```

---

## Self-Review (completed during planning)

- **Spec coverage:** isolation model → Tasks 7,10; network resolution → Task 8; ports (bases + host check) → Tasks 5,10; `.env` mechanics → Task 4; slug + DB-name caps → Tasks 2,3; DB clone (root/`MYSQL_PWD`/pipefail/CREATE DATABASE) → Task 8,10; compose-file/override/`-f` assembly → Task 6; override (external key + profiles) → Task 7; `--no-up --fresh` follow-up → Task 10; cleanup conservatism + no-upstream policy → Task 11; `list` main detection + exact name match → Task 12; commands/usage/version → Task 9; skill (path/frontmatter/body) → Task 14; operational notes → README Task 13. All spec sections map to a task.
- **Placeholder scan:** every code step contains runnable bash; no TBD/TODO.
- **Type/name consistency:** function names match the inventory and the Interfaces blocks across tasks (`swt_slugify`, `swt_db_name`, `env_get/set`, `next_free_port`, `detect_compose_file`, `compose_flags`, `render_override`, `resolve_network`, `dc_main/dc_wt`, `db_create/db_drop/db_clone`, `find_worktree_for_branch`, `worktree_dir`, `_wait_app_ready`).
- **Known deferrals (per spec, not gaps):** `--link`, PostgreSQL, lock-file diffing, `create --resume`, `--build-assets`.
