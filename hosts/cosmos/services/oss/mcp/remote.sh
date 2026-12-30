# shellcheck shell=bash
# Runs as root on Cosmos, sent by apply.sh. The SHA-256 of the token arrives on stdin.
set -euo pipefail
umask 077
action=$1 unit64=$2 name=oss-mcp port=8193
unit=/etc/systemd/system/$name.service dir=/etc/oss-mcp mirror=/opt/daisy-apps/oss/mirror

[[ $(hostname -s) == cosmos ]] || { echo 'Refused: this is not cosmos' >&2; exit 1; }
app_healthy() { systemctl is-active --quiet oss-live.service && curl -fsS -m 5 -o /dev/null http://127.0.0.1:8090/api/health; }
code_ready() { [[ -f $mirror/services/mcp/server.mjs ]]; }
modules_ready() { [[ -d $mirror/node_modules/@modelcontextprotocol/sdk && -d $mirror/node_modules/zod ]]; }
# Without a token the tools must be refused, not merely unreachable.
healthy() {
  systemctl is-active --quiet "$name.service" || return 1
  curl -fsS -m 3 -o /dev/null "http://127.0.0.1:$port/health" 2>/dev/null || return 1
  [[ $(curl -s -m 3 -o /dev/null -w '%{http_code}' -X POST "http://127.0.0.1:$port/mcp") == 401 ]] || return 1
  [[ -z $(ss -ltnH "sport = :$port" | grep -v "127.0.0.1:$port") ]]
}
say() { if "$2"; then echo "ok    $1"; else echo "NO    $1"; fi; }

case $action in
  plan)
    say 'app answers' app_healthy
    say 'app code has the MCP server' code_ready
    say 'node modules are installed' modules_ready
    say 'installed and answering on loopback' healthy
    exit 0 ;;
  rollback)
    if [[ -e $unit ]]; then systemctl disable --now "$name.service"; fi
    rm -f "$unit" "$dir/env" "$dir/env.new"
    if [[ -d $dir ]]; then rmdir "$dir"; fi
    systemctl daemon-reload
    echo 'Rolled back: the MCP server is gone. The app was not touched.'; exit 0 ;;
  apply) ;;
  *) echo 'unknown action' >&2; exit 2 ;;
esac

read -r hash
[[ $hash =~ ^[a-f0-9]{64}$ ]] || { echo 'Refused: unexpected token hash' >&2; exit 1; }
code_ready || { echo 'Refused: the app code on Cosmos has no MCP server' >&2; exit 1; }
app_healthy || { echo 'Refused: the app does not answer' >&2; exit 1; }
# Adds what is missing without wiping node_modules, which the live app is using.
if ! modules_ready; then
  # The service runs under its own user: it must be able to read the modules.
  (umask 022; cd "$mirror" && runuser -u oss -- env HOME=/opt/daisy-apps/oss/runtime/home npm_config_cache=/opt/daisy-apps/oss/cache/npm \
    PATH=/usr/local/bin:/usr/bin:/bin npm install --no-save --ignore-scripts --no-audit --no-fund </dev/null)
  modules_ready || { echo 'Failed: node modules are still missing' >&2; exit 1; }
fi
install -d -m 0700 "$dir"
printf 'OSS_MCP_TOKEN_SHA256=%s\n' "$hash" > "$dir/env.new"
mv -f "$dir/env.new" "$dir/env"
base64 -d <<<"$unit64" > "$unit"
chmod 0644 "$unit"
systemctl daemon-reload
systemctl enable "$name.service" 2>/dev/null
systemctl restart "$name.service"
for _ in $(seq 30); do
  if healthy; then app_healthy; echo 'Applied: the MCP server answers on loopback and refuses calls without a token.'; exit 0; fi
  sleep 1
done
echo 'FAILED: the MCP server does not answer. Look at: journalctl -u oss-mcp, or run rollback.' >&2
exit 1
