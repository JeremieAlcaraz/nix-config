#!/usr/bin/env bash
set -euo pipefail

CTID="${CLOVER_CTID:-115}"
PROXMOX_NODE="${CLOVER_PROXMOX_NODE:-crocus}"
TS_URL="${CLOVER_TS_URL:-https://host.tailnet.example}"

log() { printf '[clover-check] %s\n' "$*"; }

pct_sh() {
  local script="$1"
  ssh "$PROXMOX_NODE" "pct exec ${CTID} -- sh -lc $(printf '%q' "$script")"
}

http_code() { curl -sS -o /tmp/clover-check-body -w '%{http_code}' --max-time 10 "$1"; }

log "checking Proxmox CT ${CTID} is running"
ssh "$PROXMOX_NODE" "pct status ${CTID} | grep -q 'status: running'"

log "checking Tailscale self identity"
pct_sh "tailscale status --self >/dev/null"

log "checking CLIProxyAPI service"
pct_sh "systemctl is-enabled cliproxyapi-codex.service >/dev/null && systemctl is-active --quiet cliproxyapi-codex.service"

log "checking runtime files"
pct_sh "test -x /usr/local/bin/cliproxyapi && test -f /etc/cliproxyapi/config.yaml && test -d /var/lib/cliproxyapi/auth"

log "checking backup timer is enabled and active"
pct_sh "systemctl is-enabled --quiet cliproxyapi-restic-backup.timer && systemctl is-active --quiet cliproxyapi-restic-backup.timer"

log "checking latest backup service result"
pct_sh "test \"\$(systemctl show cliproxyapi-restic-backup.service -p Result --value)\" = success"

log "checking staged backup manifest and JSON auth state"
pct_sh "python3 - <<'PY'
from pathlib import Path
import json
root = Path('/var/lib/clover-backup/cliproxyapi')
manifest = json.load((root / 'manifest.json').open())
assert manifest['excluded'] == ['auth/logs']
assert not (root / 'auth' / 'logs').exists()
json_files = [root / entry['path'] for entry in manifest['entries'] if entry['kind'] == 'json-auth']
assert json_files
for path in json_files:
    json.load(path.open())
PY"

log "checking local upstream port 9768"
pct_sh "ss -ltnp | grep -q ':9768' && curl -sS --max-time 5 http://127.0.0.1:9768/ | grep -q 'CLI Proxy API Server'"

log "checking Tailscale Serve config"
pct_sh "tailscale serve status --json | grep -q '127.0.0.1:9768'"

log "checking tailnet HTTPS endpoint from marigold"
code="$(http_code "${TS_URL}/")"
[ "$code" = "200" ] || { cat /tmp/clover-check-body >&2; echo "expected ${TS_URL}/ -> 200, got $code" >&2; exit 1; }
grep -q 'CLI Proxy API Server' /tmp/clover-check-body || { cat /tmp/clover-check-body >&2; echo "unexpected body from ${TS_URL}/" >&2; exit 1; }

log "OK"
