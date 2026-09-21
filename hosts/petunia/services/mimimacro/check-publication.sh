#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
SOURCE="${MIMIMACRO_SOURCE:-$HOME/Downloads/mimimacro-poc}"
PUBLIC_URL=https://host.tailnet.example

python3 - "$ROOT/ops/tailscale/services.json" <<'PY'
import json, sys
with open(sys.argv[1], encoding='utf-8') as handle:
    payload = json.load(handle)
matches = [entry for entry in payload.get('services', []) if entry.get('name') == 'mimimacro']
assert matches == [{
    'name': 'mimimacro',
    'host': 'root@petunia',
    'port': 7331,
    'autoApproveTag': 'tag:newmachine',
    'transport': 'tailscale-ssh',
}]
PY

tailscale ping -c 1 petunia >/dev/null
# shellcheck disable=SC2016 # Variables and jq expression are evaluated remotely.
tailscale ssh root@petunia 'set -euo pipefail; /opt/mimimacro/ops/check-runtime.sh; config=$(tailscale serve get-config --all); jq -e '\''.services["svc:mimimacro"].endpoints["tcp:443"] == "http://127.0.0.1:7331"'\'' <<<"$config" >/dev/null'
token=$(tr -d '[:space:]' <"$SOURCE/.data/token")
public_healthy=0
for _ in $(seq 1 18); do
  if curl -fsS --max-time 5 "$PUBLIC_URL/health" | jq -e '.ok == true' >/dev/null \
    && curl -fsS --max-time 5 -H "Authorization: Bearer $token" "$PUBLIC_URL/v1/recipes" | jq -e '([.recipes[].id] | sort) == ["bienici-basic", "seloger-basic"]' >/dev/null \
    && curl -fsS --max-time 5 -H "Authorization: Bearer $token" "$PUBLIC_URL/v1/capabilities" | jq -e '.enabledExecutionModes == ["current_tab"] and .enabledRepairModes == ["manual"]' >/dev/null; then
    public_healthy=1
    break
  fi
  sleep 5
done
[[ "$public_healthy" == 1 ]] || { echo "private URL did not become healthy: $PUBLIC_URL" >&2; exit 1; }
printf 'MimiMacro Hub private HTTPS publication check passed: %s\n' "$PUBLIC_URL"
