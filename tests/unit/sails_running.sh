# cmd_up step 3 must `down` a project that is running under a PLAIN `sail up` (no sails
# marker in its config_files label yet) so host :80 is freed before ensure-proxy binds it.
# _sails_dir_running keys off the working_dir label across ANY compose config; the
# sails-marker-scoped _sails_running_dirs (used by `list`) must NOT see the plain stack.
# Stubs live inside the command-substitution subshells so they don't leak to sibling tests;
# assertions run in the parent shell so a failure actually counts. Each stub emits the shape
# the real `docker` would for that function's --format string (single vs. two labels).

# _sails_all_running_dirs uses `--format '{{.Label "…working_dir"}}'` -> one field per line.
running="$(
  docker() { [[ "$1" == ps ]] && printf '%s\n' "/home/x/gru-hub"; }
  _sails_dir_running /home/x/gru-hub && echo yes || echo no
)"
assert_eq yes "$running"           "dir running detected for a plain (un-adopted) sail stack"

not_running="$(
  docker() { [[ "$1" == ps ]] && printf '%s\n' "/home/x/gru-hub"; }
  _sails_dir_running /home/x/other && echo yes || echo no
)"
assert_eq no "$not_running"        "unrelated dir is not reported running"

# _sails_running_dirs (list) uses two labels: config_files<TAB>working_dir. A plain stack's
# config_files has NO compose.sails.yaml, so the sails-scoped detector must ignore it.
list_sees="$(
  docker() { [[ "$1" == ps ]] && printf '%s\t%s\n' "/home/x/gru-hub/compose.yaml" "/home/x/gru-hub"; }
  _sails_running_dirs | grep -qxF /home/x/gru-hub && echo yes || echo no
)"
assert_eq no "$list_sees"          "list detector ignores a plain (non-sails) stack"
