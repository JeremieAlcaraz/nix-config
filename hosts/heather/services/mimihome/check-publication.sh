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
matches = [entry for entry in payload.get("services", []) if entry.get("name") == "mimihome"]
assert len(matches) == 1
assert matches[0] == {
    "name": "mimihome",
    "host": "root@heather",
    "port": 5173,
    "autoApproveTag": "tag:newmachine",
    "transport": "tailscale-ssh",
    "accessSources": ["autogroup:members", "192.0.2.20", "192.0.2.20"],
}
PY

tailscale ping -c 1 heather >/dev/null
tailscale ssh root@heather 'bash -s' <<'REMOTE'
set -euo pipefail
systemctl is-active --quiet mimihome.service
systemctl is-active --quiet mimihome-restic-backup.timer
config="$(tailscale serve get-config --all)"
jq -e '.services["svc:mimihome"].endpoints["tcp:443"] == "http://127.0.0.1:5173"' <<<"$config" >/dev/null
status="$(tailscale status --json)"
jq -e '.Self.Tags | index("tag:newmachine")' <<<"$status" >/dev/null
jq -e '.Self.CapMap["service-host"] != null' <<<"$status" >/dev/null
for port in 5173 8090 8091; do
  ss -ltnH "( sport = :$port )" | grep -Eq '127\.0\.0\.1:'"$port"'([[:space:]]|$)'
  ! ss -ltnH "( sport = :$port )" | grep -Eq '(^|[[:space:]])(0\.0\.0\.0|\[::\]|\*):'
 done
curl -fsS --max-time 5 -H 'Host: host.tailnet.example' http://127.0.0.1:5173/ | grep -Fq '<div id="root"></div>'
curl -fsS --max-time 5 -H 'Host: host.tailnet.example' http://127.0.0.1:5173/api/health | jq -e '.code == 200' >/dev/null
REMOTE

public_healthy=0
for _ in $(seq 1 90); do
  if curl -fsS --max-time 5 "$PUBLIC_URL/" | grep -Fq '<div id="root"></div>' \
    && curl -fsS --max-time 5 "$PUBLIC_URL/api/health" | jq -e '.code == 200' >/dev/null \
    && curl -fsS --max-time 5 "$PUBLIC_URL/saved" | grep -Fq '<div id="root"></div>'; then
    public_healthy=1
    break
  fi
  sleep 1
done
[[ "$public_healthy" == 1 ]] || { echo "private URL did not become healthy: $PUBLIC_URL" >&2; exit 1; }
printf 'Mimihome private HTTPS publication check passed: %s\n' "$PUBLIC_URL"
