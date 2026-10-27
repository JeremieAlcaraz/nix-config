#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
SERVICE=mimijob
HOST=root@jonquil
BACKEND_PORT=5174
PUBLIC_URL=https://host.tailnet.example

python3 - "$ROOT/ops/tailscale/services.json" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as handle:
    payload = json.load(handle)
matches = [entry for entry in payload.get("services", []) if entry.get("name") == "mimijob"]
if len(matches) != 1:
    raise SystemExit("ops/tailscale/services.json must declare exactly one mimijob service")
expected = {
    "name": "mimijob",
    "host": "root@jonquil",
    "port": 5174,
    "autoApproveTag": "tag:newmachine",
    "transport": "tailscale-ssh",
    "accessSources": ["autogroup:members", "192.0.2.20"],
}
if matches[0] != expected:
    raise SystemExit(f"unexpected mimijob service declaration: {matches[0]}")
PY

case "$MODE" in
  dry-run)
    cat <<EOF
Mimijob private publication plan
  service:      svc:$SERVICE
  host:         $HOST (tag:newmachine)
  endpoint:     HTTPS 443 -> http://127.0.0.1:$BACKEND_PORT
  URL:          $PUBLIC_URL
  access:       autogroup:members + Freesia 192.0.2.20 -> svc:$SERVICE:443
  policy:       targeted sync for svc:$SERVICE
  rollback:     drain then remove only svc:$SERVICE HTTPS 443
  preserves:    other Services/Serve entries, runtime, data, backup, Proxmox and Notion

No Tailscale policy, Service, Serve endpoint, runtime, data, backup, Proxmox or Notion state is changed in dry-run.
EOF
    exit 0
    ;;
  apply) ;;
  *) echo "usage: $0 [dry-run|apply] [MIMIJOB-TAILSCALE-JONQUIL]" >&2; exit 2 ;;
esac

[[ "$CONFIRMATION" == MIMIJOB-TAILSCALE-JONQUIL ]] || {
  echo "exact confirmation required: MIMIJOB-TAILSCALE-JONQUIL" >&2
  exit 2
}
git -C "$ROOT" diff --quiet
git -C "$ROOT" diff --cached --quiet
[[ "$(git -C "$ROOT" rev-parse HEAD)" == "$(git -C "$ROOT" rev-parse '@{upstream}')" ]] || {
  echo "infra HEAD must be pushed before publication" >&2
  exit 1
}

tailscale ping -c 1 jonquil >/dev/null
"$ROOT/scripts/tailscale/ts-policy-sync.py" --service "$SERVICE" --apply
"$ROOT/scripts/tailscale/ts-service-ensure.py" "$SERVICE" 443 --comment "Private Mimijob live workspace on Jonquil"
"$ROOT/scripts/tailscale/ts-serve-on-host.sh" "$HOST" "$SERVICE" "$BACKEND_PORT" http tailscale-ssh
"$ROOT/hosts/jonquil/services/mimijob/check-publication.sh"

printf 'Mimijob private publication converged at %s\n' "$PUBLIC_URL"
