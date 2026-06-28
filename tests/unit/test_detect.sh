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
assert_eq "-f docker-compose.yml -f docker-compose.override.yml " \
  "$(compose_flags "$tmp/b" main)" "main flags include project override (no ours)"

# explicit override via env var
assert_eq "custom.yml" "$(SWT_COMPOSE_FILE=custom.yml detect_compose_file "$tmp/a")" "env override"

# COMPOSE_FILE env string for the worktree .env (colon-joined, ours last)
assert_eq "compose.yaml:compose.sail-worktree.yaml" \
  "$(compose_file_env "$tmp/a")" "compose_file_env, no project override"
assert_eq "docker-compose.yml:docker-compose.override.yml:compose.sail-worktree.yaml" \
  "$(compose_file_env "$tmp/b")" "compose_file_env keeps project override"

# no compose file found — compose_flags must fail with status 1
mkdir -p "$tmp/empty"
assert_status 1 compose_flags "$tmp/empty" main

rm -rf "$tmp"
