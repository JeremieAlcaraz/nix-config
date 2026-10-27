#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
PUBLIC_URL=https://host.tailnet.example

for command in curl jq tailscale python3; do
  command -v "$command" >/dev/null || { echo "missing command: $command" >&2; exit 1; }
done

python3 - "$ROOT/ops/tailscale/services.json" <<'PY'
import json
import sys
with open(sys.argv[1], encoding="utf-8") as handle:
    payload = json.load(handle)
matches = [entry for entry in payload.get("services", []) if entry.get("name") == "mimijob"]
assert len(matches) == 1
assert matches[0] == {
    "name": "mimijob",
    "host": "root@jonquil",
    "port": 5174,
    "autoApproveTag": "tag:newmachine",
    "transport": "tailscale-ssh",
    "accessSources": ["autogroup:members", "192.0.2.20"],
}
PY

tailscale ping -c 1 jonquil >/dev/null
tailscale ping -c 1 host.tailnet.example >/dev/null
tailscale ssh root@jonquil 'bash -s' <<'REMOTE'
set -euo pipefail
systemctl is-active --quiet mimijob.service
systemctl is-active --quiet mimijob-restic-backup.timer
config="$(tailscale serve get-config --all)"
jq -e '.services["svc:mimijob"].endpoints["tcp:443"] == "http://127.0.0.1:5174"' <<<"$config" >/dev/null
! jq -e '.services["svc:mimijob"] | .. | objects | select((.Funnel? == true) or (.funnel? == true))' <<<"$config" >/dev/null
status="$(tailscale status --json)"
jq -e '.Self.Tags | index("tag:newmachine")' <<<"$status" >/dev/null
jq -e '.Self.CapMap["service-host"] != null' <<<"$status" >/dev/null
for port in 5174 8092 8093; do
  ss -ltnH "( sport = :$port )" | grep -Eq '127\.0\.0\.1:'"$port"'([[:space:]]|$)'
  ! ss -ltnH "( sport = :$port )" | grep -Eq '(^|[[:space:]])(0\.0\.0\.0|\[::\]|\*):'
done
curl -fsS --max-time 5 -H 'Host: host.tailnet.example' http://127.0.0.1:5174/ | grep -Fq '<div id="root"></div>'
curl -fsS --max-time 5 -H 'Host: host.tailnet.example' http://127.0.0.1:5174/api/health | jq -e '.code == 200' >/dev/null
direct_status="$(curl -sS --max-time 5 -o /dev/null -w '%{http_code}' http://127.0.0.1:8093/api/models)"
proxy_status="$(curl -sS --max-time 5 -o /dev/null -w '%{http_code}' -H 'Host: host.tailnet.example' http://127.0.0.1:5174/api/models)"
[[ "$direct_status" == "$proxy_status" && "$proxy_status" != 000 ]]
REMOTE

public_healthy=0
for _ in $(seq 1 90); do
  if curl -fsS --max-time 5 "$PUBLIC_URL/" | grep -Fq '<div id="root"></div>' \
    && curl -fsS --max-time 5 "$PUBLIC_URL/api/health" | jq -e '.code == 200' >/dev/null \
    && curl -fsS --max-time 5 "$PUBLIC_URL/offres" | grep -Fq '<div id="root"></div>'; then
    public_healthy=1
    break
  fi
  sleep 1
done
[[ "$public_healthy" == 1 ]] || { echo "private URL did not become healthy: $PUBLIC_URL" >&2; exit 1; }

# Node 22 provides a standards-compatible WebSocket client. Opening the Vite
# HMR endpoint through the service proves that Tailscale Serve preserves WSS.
tailscale ssh root@jonquil 'bash -s' <<'REMOTE_WSS'
set -euo pipefail
vite_client="$(curl -fsS --max-time 5 https://host.tailnet.example/@vite/client)"
ws_token="$(sed -nE 's/^const wsToken = "([^"]+)";$/\1/p' <<<"$vite_client" | head -1)"
[[ -n "$ws_token" ]]
WSS_URL="wss://host.tailnet.example/?token=$ws_token" \
  /opt/infra/mimijob/node/bin/node --input-type=module <<'NODE'
setTimeout(() => { console.error("WSS timeout"); process.exit(1) }, 10000);
const ws = new WebSocket(process.env.WSS_URL, "vite-hmr");
ws.addEventListener("open", () => process.exit(0));
ws.addEventListener("error", () => process.exit(1));
NODE
REMOTE_WSS

printf 'Mimijob private HTTPS, same-origin API and WSS publication check passed: %s\n' "$PUBLIC_URL"
