# `poweroff` downs every RUNNING sails-managed project, then the shared proxy.
# We stub the two Docker-touching seams (_sails_running_dirs and the down/proxy
# helpers) so the test stays pure; assertions run in the parent shell.

# Fixture: two "running" project dirs, one carrying the marker, one whose marker
# has vanished (exercises the best-effort branch).
_pf_root="$(mktemp -d)"
mkdir -p "$_pf_root/alpha" "$_pf_root/bravo"
: > "$_pf_root/alpha/compose.sails.yaml"   # marker present
# bravo: no marker

out="$(
  _sails_running_dirs() { printf '%s\n%s\n' "$_pf_root/alpha" "$_pf_root/bravo"; }
  sails_dc() { echo "sails_dc:$1"; }                       # marker path
  docker() { echo "docker:$*"; }                           # bravo fallback: `docker compose down`
  _sails_proxy_up() { return 0; }                          # proxy running
  sails_proxy_down() { echo "proxy_down"; }
  cmd_poweroff
)"

assert_contains "$out" "sails_dc:$_pf_root/alpha"  "downs the marked project via sails_dc"
assert_contains "$out" "docker:compose down"       "downs the marker-less project via plain compose"
assert_contains "$out" "proxy_down"                "stops the proxy when it is running"
assert_contains "$out" "poweroff: complete"        "reports completion"

# No running projects + proxy already down -> reports both, still completes.
out2="$(
  _sails_running_dirs() { :; }
  _sails_proxy_up() { return 1; }
  cmd_poweroff
)"
assert_contains "$out2" "no running sails projects." "empty case reported"
assert_contains "$out2" "proxy: not running"         "idle proxy reported"
assert_contains "$out2" "poweroff: complete"         "empty case still completes"

rm -rf "$_pf_root"
