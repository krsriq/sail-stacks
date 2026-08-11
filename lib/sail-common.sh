#!/usr/bin/env bash
# sail-common.sh — pure, Docker-free helpers shared by sail-worktree and sails.
# Sourced by both tools. Existing swt_ names are kept to limit the refactor's blast radius.
# No `set -euo pipefail` here — the sourcing script owns shell options.

# ---------- naming / hashing ----------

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

# `_prune_db_where` protects `<testbase>_test_%` (ParaTest children), so a `test*` slug must
# never land in that namespace.
swt_test_db_name() { # TEST_BASE SLUG BRANCH
  local test_base="$1" slug="$2" branch="$3" max
  [[ "$slug" == test || "$slug" == test_* ]] && slug="wt_$slug"
  max=$(( 64 - ${#test_base} - 1 ))
  (( max > 40 )) && max=40
  printf '%s_%s' "$test_base" "$(swt_fit_slug "$slug" "$max" "$branch")"
}

swt_url_host() { # URL -> bare host (no scheme, :port, or path)
  local u="$1"
  u="${u#*://}"     # strip scheme://
  u="${u%%/*}"      # strip /path
  u="${u%%:*}"      # strip :port
  printf '%s' "$u"
}

swt_host_label() { # SLUG -> DNS label (underscores become dashes)
  printf '%s' "${1//_/-}"
}

swt_router_name() { # HOST -> globally-unique Traefik router id (non-alnum -> dash, + host hash so distinct hosts never collide)
  printf '%s-%s' "${1//[^a-zA-Z0-9]/-}" "$(swt_short_hash "$1")"
}

# ---------- env file get/set ----------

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

# ---------- compose file detection ----------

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

# ---------- gitignore ----------

gitignore_override() { # WT_DIR
  local gi="$1/.gitignore"
  grep -qxF 'compose.sail-worktree.yaml' "$gi" 2>/dev/null \
    || printf '\ncompose.sail-worktree.yaml\n' >> "$gi"
}

# ---------- port allocation ----------
# _used_ports / allocate_port take a DIRSRC: the NAME of a function that prints one
# project directory per line. sail-worktree passes _all_checkout_dirs (its git
# worktrees); sails passes _sails_project_dirs (its marker-glob projects). This
# is what keeps port uniqueness correct for each tool without a shared registry.

next_free_port() { # BASE USED...
  local base="$1"; shift || true
  local used=" $* " p="$base"
  while [[ "$used" == *" $p "* ]]; do p=$(( p + 1 )); done
  printf '%s' "$p"
}

_host_bound() { # PORT -> 0 if bound
  ss -ltn 2>/dev/null | grep -q ":$1[[:space:]]"
}

_used_ports() { # KEY DIRSRC
  local key="$1" dirsrc="$2" p d
  while IFS= read -r d; do
    [[ -f "$d/.env" ]] || continue
    p="$(env_get "$d/.env" "$key")"; [[ -n "$p" ]] && printf '%s ' "$p"
  done < <("$dirsrc")
}

allocate_port() { # KEY BASE DIRSRC
  local key="$1" base="$2" dirsrc="$3" cand
  cand="$base"
  while :; do
    cand="$(next_free_port "$cand" $(_used_ports "$key" "$dirsrc"))"
    if _host_bound "$cand"; then cand=$(( cand + 1 )); continue; fi
    break
  done
  printf '%s' "$cand"
}

# ---------- key-agnostic (generic) port reservation ----------
# allocate_port reserves against ONE key across projects; the helpers below reserve against
# EVERY numeric *_PORT key. That's what lets a project's bespoke publish (a second Vite via
# VITE_SITE_PORT, an extra dev server, ...) avoid collision with any other key's port — a
# fixed key list can't. Both sails (over its projects) and sail-worktree (over its checkouts
# + sails projects) allocate through this, so the two tools honor one another's reservations.

# Adopted sails projects: dirs under SAILS_ROOTS (colon-separated, default ~/htdocs) holding
# the compose.sails.yaml marker. Defined here so sail-worktree can fold sails projects into
# its reservation pool without duplicating the glob. Yields nothing when no roots exist.
sails_project_dirs() {
  local root d roots="${SAILS_ROOTS:-$HOME/htdocs}"
  local IFS=:
  for root in $roots; do
    [[ -d "$root" ]] || continue
    for d in "$root"/*/; do
      [[ -f "${d}compose.sails.yaml" ]] && printf '%s\n' "${d%/}"
    done
  done
  return 0
}

# Every numeric *_PORT value across the .envs enumerated by DIRSRC (a function name, as
# allocate_port takes), plus DIR's own .env (which may not be enumerated yet on first wire).
# Deliberately key-agnostic — over-reserving a few numbers is free.
_all_port_values() { # DIR DIRSRC
  local dir="$1" dirsrc="$2"
  { "$dirsrc"; printf '%s\n' "$dir"; } | sort -u | while IFS= read -r d; do
    [[ -f "$d/.env" ]] || continue
    grep -hE '^[A-Za-z_]*PORT=[0-9]+$' "$d/.env" 2>/dev/null | cut -d= -f2
  done | tr '\n' ' '
}

# First port >= SEED free of every *_PORT reservation (via DIRSRC) AND not currently host-bound.
# The host-bind probe rejects any RUNNING stack's port regardless of which tool owns it; the
# reservation pool additionally dodges STOPPED stacks' persisted ports.
alloc_generic_port() { # SEED DIR DIRSRC -> port
  local cand="$1" dir="$2" dirsrc="$3"
  while :; do
    cand="$(next_free_port "$cand" $(_all_port_values "$dir" "$dirsrc"))"
    if _host_bound "$cand"; then cand=$(( cand + 1 )); continue; fi
    break
  done
  printf '%s' "$cand"
}

# ---------- traefik ----------
# One route's router+service labels (indent 6, single-quoted). The shared enable/network
# lines are emitted once per service by the caller, not here. ROUTER is the Traefik router
# id (e.g. the router base for the app, "<base>-reverb" for reverb).

traefik_labels() { # ROUTER HOST PORT
  local r="$1" host="$2" port="$3" ep="${SWT_TRAEFIK_ENTRYPOINT:-web}"
  printf "      - 'traefik.http.routers.%s.rule=Host(\`%s\`)'\n" "$r" "$host"
  printf "      - 'traefik.http.routers.%s.entrypoints=%s'\n" "$r" "$ep"
  printf "      - 'traefik.http.routers.%s.service=%s'\n" "$r" "$r"
  printf "      - 'traefik.http.services.%s.loadbalancer.server.port=%s'\n" "$r" "$port"
}

# ---------- compose ports parsing (full-auto publish derivation) ----------

# Parse the base compose's ports: declarations WITHOUT docker (render must work with the
# stack down). Emits one "SVC HOST_TOKEN CONTAINER_TOKEN" line per publish; a token is a
# literal port or a '${VAR:-default}' reference (resolved later against .env). Understands
# the Sail layout — block lists under a service-level ports: key; an optional 'ip:' prefix
# and '/proto' suffix are dropped. Pure line-by-line parse, no YAML lib.
sails_compose_ports() { # DIR
  local dir="$1" base; base="$(detect_compose_file "$dir")" || return 1
  local line insvc=0 svcind="" svc="" inports=0 ind name entry masked h c
  local -a parts
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" =~ ^services:[[:space:]]*$ ]]; then insvc=1; svc=""; inports=0; continue; fi
    [[ "$line" =~ ^[^[:space:]] ]] && { insvc=0; inports=0; continue; }
    (( insvc )) || continue
    if [[ "$line" =~ ^([[:space:]]+)([A-Za-z0-9._-]+):[[:space:]]*$ ]]; then
      ind="${#BASH_REMATCH[1]}"; name="${BASH_REMATCH[2]}"
      [[ -z "$svcind" ]] && svcind="$ind"
      if (( ind == svcind )); then svc="$name"; inports=0
      elif [[ "$name" == ports && -n "$svc" ]]; then inports=1
      else inports=0; fi
      continue
    fi
    (( inports )) || continue
    if [[ "$line" =~ ^[[:space:]]+-[[:space:]]*(.*)$ ]]; then
      entry="${BASH_REMATCH[1]}"
      entry="${entry%\'}"; entry="${entry#\'}"; entry="${entry%\"}"; entry="${entry#\"}"
      entry="${entry%%/*}"                              # strip /tcp|/udp
      # '${VAR:-def}' embeds ':-' — mask it so the host:container split on ':' stays clean.
      masked="${entry//:-/$'\x01'}"
      IFS=':' read -ra parts <<< "$masked"
      case "${#parts[@]}" in
        2) h="${parts[0]}"; c="${parts[1]}" ;;
        3) h="${parts[1]}"; c="${parts[2]}" ;;          # ip:host:container -> drop ip
        *) continue ;;                                  # container-only publish: no stable host port
      esac
      h="${h//$'\x01'/:-}"; c="${c//$'\x01'/:-}"
      [[ -n "$h" && -n "$c" ]] && printf '%s %s %s\n' "$svc" "$h" "$c"
    else
      inports=0                                         # any non-list line ends the ports block
    fi
  done < "$dir/$base"
}

# Resolve one port token — a literal, '${VAR}', or '${VAR:-default}' — against an .env file.
# Status 1 when the result isn't numeric (unset var without default, or junk).
resolve_port_token() { # TOKEN ENVFILE
  local t="$1" env="$2" v
  if [[ "$t" =~ ^\$\{([A-Za-z_][A-Za-z0-9_]*)(:-([0-9]+))?\}$ ]]; then
    v="$(env_get "$env" "${BASH_REMATCH[1]}")"
    v="${v:-${BASH_REMATCH[3]}}"
  else
    v="$t"
  fi
  [[ "$v" =~ ^[0-9]+$ ]] || return 1
  printf '%s' "$v"
}

# ---------- extra service routes ----------
# Parse a project's route declaration — "sub=service:port,sub2=service2:port2" — into one
# "SUB SERVICE PORT" record per line, so a caller can emit a Traefik-routed compose block per
# entry (see sails's render_sails_override). Whitespace around entries is tolerated; a
# malformed entry (missing '=' or ':', empty field, or non-numeric port) is skipped with a
# warning rather than aborting the whole render. Pure — no Docker, no file IO.
parse_routes() { # SPEC -> "SUB SERVICE PORT" lines
  local spec="$1" entry sub rest svc port
  # Values read from .env keep any surrounding quotes literally (env_get is a raw grep/cut);
  # strip one matching pair so SAILS_ROUTES="a=b:1" and SAILS_ROUTES=a=b:1 behave the same.
  [[ "$spec" == \"*\" ]] && spec="${spec#\"}" && spec="${spec%\"}"
  [[ "$spec" == \'*\' ]] && spec="${spec#\'}" && spec="${spec%\'}"
  local IFS=,
  for entry in $spec; do
    entry="${entry//[[:space:]]/}"
    [[ -z "$entry" ]] && continue
    sub="${entry%%=*}"; rest="${entry#*=}"
    svc="${rest%%:*}"; port="${rest##*:}"
    if [[ "$entry" != *=* || "$rest" != *:* || -z "$sub" || -z "$svc" || -z "$port" || ! "$port" =~ ^[0-9]+$ ]]; then
      echo "sails: ignoring malformed route '$entry' (want sub=service:port)" >&2
      continue
    fi
    printf '%s %s %s\n' "$sub" "$svc" "$port"
  done
}

# ---------- Claude Code guard hook ----------

sails_user_settings_path() { # -> PATH, status 1 when HOME is unset
  [[ -n "${HOME:-}" ]] || return 1
  printf '%s/.claude/settings.json' "$HOME"
}

# Marker-style check (no jq): the guard's filename can only appear as a wired command.
# An entry pointing at a deleted checkout is stale, not installed.
sails_settings_has_guard_hook() { # FILE
  [[ -f "$1" ]] || return 1
  grep -qF 'sail-worktree-guard.sh' "$1" || return 1
  local script
  script="$(grep -o '/[^"[:space:]]*sail-worktree-guard\.sh' "$1" | head -n1 || true)"
  [[ -n "$script" ]] || return 0
  [[ -f "$script" ]]
}

sails_guard_hook_installed() { # DIR
  sails_settings_has_guard_hook "$1/.claude/settings.json" && return 0
  local user_settings
  user_settings="$(sails_user_settings_path)" || return 1
  sails_settings_has_guard_hook "$user_settings"
}

sails_warn_missing_guard_hook() { # DIR
  sails_guard_hook_installed "$1" && return 0
  echo "note: the worktree guard hook isn't installed (checked .claude/settings.json and ~/.claude/settings.json) — run 'sails install-hooks --user' once, or 'sails install-hooks' per project." >&2
  return 0
}
