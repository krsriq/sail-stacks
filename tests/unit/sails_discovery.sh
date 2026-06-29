rd="$(mktemp -d)"
mkdir -p "$rd/gru-hub" "$rd/sc-international"
for p in gru-hub sc-international; do
  : > "$rd/$p/compose.sails.yaml"
  cat > "$rd/$p/.env" <<EOF
APP_URL=http://$p.localhost
FORWARD_DB_PORT=334${p:0:1}0
EOF
done
# NB: the docker stub + env overrides live INSIDE the command-substitution subshells
# (so they don't leak to sibling test files sourced in the same runner), but the
# assertions run in the PARENT shell — an assert inside a ( ) subshell increments
# SWT_TESTS_FAIL only in that subshell, so the runner would report green on a real
# failure. The stub is repeated in each subshell for that isolation.
run="$(
  SAILS_ROOTS="$rd"; SAILS_ROOTS="$rd"
  # stub docker: gru-hub is "running", sc-international is not
  docker() {
    if [[ "$1" == ps ]]; then
      printf '%s\t%s\n' "$rd/gru-hub/compose.yaml,$rd/gru-hub/compose.sails.yaml" "$rd/gru-hub"
    fi
  }
  _sails_running_dirs
)"
assert_eq "$rd/gru-hub" "$run"                          "running set = marker-labelled containers"

rows="$(
  SAILS_ROOTS="$rd"; SAILS_ROOTS="$rd"
  docker() {
    if [[ "$1" == ps ]]; then
      printf '%s\t%s\n' "$rd/gru-hub/compose.yaml,$rd/gru-hub/compose.sails.yaml" "$rd/gru-hub"
    fi
  }
  sails_list_rows
)"
assert_contains "$rows" "gru-hub"                       "row for gru-hub"
assert_contains "$rows" "sc-international"              "row for stopped sc-international (marker glob)"
# gru-hub running, sc stopped
assert_contains "$rows" $'gru-hub\t'"$rd/gru-hub"$'\trunning' "gru-hub marked running"
assert_contains "$rows" $'sc-international\t'"$rd/sc-international"$'\tstopped' "sc marked stopped"
assert_contains "$rows" "http://mailpit.gru-hub.localhost" "mailpit URL derived"
rm -rf "$rd"
