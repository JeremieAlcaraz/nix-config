#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
CONFIRM="MIMIMACRO-TAILSCALE-HEATHER"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
SERVICE=mimimacro
HOST=root@heather
BACKEND_PORT=7331
PUBLIC_URL=https://host.tailnet.example

python3 - "$ROOT/ops/tailscale/services.json" <<'PY'
import json, sys
with open(sys.argv[1], encoding='utf-8') as handle:
    payload = json.load(handle)
matches = [entry for entry in payload.get('services', []) if entry.get('name') == 'mimimacro']
expected = {'name':'mimimacro','host':'root@heather','port':7331,'autoApproveTag':'tag:newmachine','transport':'tailscale-ssh'}
if matches != [expected]:
    raise SystemExit(f'unexpected MimiMacro service declaration: {matches}')
PY

case "$MODE" in
  dry-run)
    cat <<EOF
MimiMacro private publication plan
  service:      svc:$SERVICE
  host:         $HOST
  endpoint:     HTTPS 443 -> http://127.0.0.1:$BACKEND_PORT
  URL:          $PUBLIC_URL
  access:       tailnet members only
  confirmation: $CONFIRM
EOF
    exit 0
    ;;
  apply)
    [[ "$CONFIRMATION" == "$CONFIRM" ]] || { echo "exact confirmation required: $CONFIRM" >&2; exit 2; }
    ;;
  *) echo "usage: $0 [dry-run|apply] [confirmation]" >&2; exit 2 ;;
esac

[[ -z "$(git -C "$ROOT" status --porcelain --untracked-files=no)" ]] || { echo 'tracked infra files must be clean' >&2; exit 1; }
[[ "$(git -C "$ROOT" rev-parse HEAD)" == "$(git -C "$ROOT" rev-parse '@{upstream}')" ]] || { echo 'infra HEAD must be pushed' >&2; exit 1; }
"$ROOT/hosts/heather/services/mimimacro/check-runtime.sh" 2>/dev/null || tailscale ssh "$HOST" '/opt/mimimacro/ops/check-runtime.sh'
"$ROOT/scripts/tailscale/ts-policy-sync.py" --service "$SERVICE" --apply
"$ROOT/scripts/tailscale/ts-service-ensure.py" "$SERVICE" 443 --comment "Temporary private MimiMacro Hub POC on Heather"
"$ROOT/scripts/tailscale/ts-serve-on-host.sh" "$HOST" "$SERVICE" "$BACKEND_PORT" http tailscale-ssh
"$ROOT/hosts/heather/services/mimimacro/check-publication.sh"
