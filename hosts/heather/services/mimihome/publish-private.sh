#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
SERVICE=mimihome
HOST=root@heather
BACKEND_PORT=5173
PUBLIC_URL=https://host.tailnet.example

python3 - "$ROOT/ops/tailscale/services.json" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as handle:
    payload = json.load(handle)
matches = [entry for entry in payload.get("services", []) if entry.get("name") == "mimihome"]
if len(matches) != 1:
    raise SystemExit("ops/tailscale/services.json must declare exactly one mimihome service")
expected = {
    "name": "mimihome",
    "host": "root@heather",
    "port": 5173,
    "autoApproveTag": "tag:newmachine",
    "transport": "tailscale-ssh",
    "accessSources": ["autogroup:members", "192.0.2.20", "192.0.2.20"],
}
if matches[0] != expected:
    raise SystemExit(f"unexpected mimihome service declaration: {matches[0]}")
PY

case "$MODE" in
  dry-run)
    cat <<EOF
Mimihome private publication plan
  service:      svc:$SERVICE
  host:         $HOST (tag:newmachine)
  endpoint:     HTTPS 443 -> http://127.0.0.1:$BACKEND_PORT
  URL:          $PUBLIC_URL
  access:       autogroup:members + Petunia 192.0.2.20 + Freesia 192.0.2.20 -> svc:$SERVICE:443
  policy:       targeted sync for svc:$SERVICE
  rollback:     drain then remove only svc:$SERVICE HTTPS 443
  preserves:    identity, other Serve entries, runtime, data and backup

No Tailscale policy, Service, Serve endpoint, runtime, data, backup or Notion state is changed in dry-run.
EOF
    exit 0
    ;;
  apply) ;;
  *) echo "usage: $0 [dry-run|apply] [MIMIHOME-TAILSCALE-HEATHER]" >&2; exit 2 ;;
esac

[[ "$CONFIRMATION" == MIMIHOME-TAILSCALE-HEATHER ]] || {
  echo "exact confirmation required: MIMIHOME-TAILSCALE-HEATHER" >&2
  exit 2
}
[[ -z "$(git -C "$ROOT" status --porcelain)" ]] || { echo "infra checkout must be clean" >&2; exit 1; }
[[ "$(git -C "$ROOT" rev-parse HEAD)" == "$(git -C "$ROOT" rev-parse '@{upstream}')" ]] || {
  echo "infra HEAD must be pushed before publication" >&2
  exit 1
}

tailscale ping -c 1 heather >/dev/null
"$ROOT/scripts/tailscale/ts-policy-sync.py" --service "$SERVICE" --apply
"$ROOT/scripts/tailscale/ts-service-ensure.py" "$SERVICE" 443 --comment "Private Mimihome live workspace on Heather"
"$ROOT/scripts/tailscale/ts-serve-on-host.sh" "$HOST" "$SERVICE" "$BACKEND_PORT" http tailscale-ssh
"$ROOT/hosts/heather/services/mimihome/check-publication.sh"

printf 'Mimihome private publication converged at %s\n' "$PUBLIC_URL"
