#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
CONFIRM=MIMIMACRO-CUTOVER-PETUNIA
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
SERVICE=mimimacro
OLD_HOST=root@heather
NEW_HOST=root@petunia
PORT=7331

python3 - "$ROOT/ops/tailscale/services.json" <<'PY'
import json, sys
payload=json.load(open(sys.argv[1], encoding='utf-8'))
matches=[x for x in payload['services'] if x['name']=='mimimacro']
expected={'name':'mimimacro','host':'root@petunia','port':7331,'autoApproveTag':'tag:newmachine','transport':'tailscale-ssh'}
if matches != [expected]: raise SystemExit(f'unexpected MimiMacro service declaration: {matches}')
PY

case "$MODE" in
  dry-run)
    cat <<EOF
MimiMacro single-owner cutover plan
  old owner:    $OLD_HOST
  new owner:    $NEW_HOST
  stable URL:   https://host.tailnet.example
  sequence:     validate Petunia; drain Heather; advertise/serve Petunia; validate HTTPS
  rollback:     drain Petunia before restoring Heather
  confirmation: $CONFIRM
EOF
    exit 0 ;;
  apply) [[ "$CONFIRMATION" == "$CONFIRM" ]] || { echo "exact confirmation required: $CONFIRM" >&2; exit 2; } ;;
  *) echo "usage: $0 [dry-run|apply] [confirmation]" >&2; exit 2 ;;
esac

[[ -z "$(git -C "$ROOT" status --porcelain --untracked-files=no)" ]] || { echo 'tracked infra files must be clean' >&2; exit 1; }
[[ "$(git -C "$ROOT" rev-parse HEAD)" == "$(git -C "$ROOT" rev-parse '@{upstream}')" ]] || { echo 'infra HEAD must be pushed before cutover' >&2; exit 1; }
"$ROOT/hosts/petunia/scripts/check.sh"
"$ROOT/hosts/petunia/services/mimimacro/run-continuity-check.sh" apply MIMIMACRO-CONTINUITY-PETUNIA

cutover_complete=0
rollback() {
  [[ "$cutover_complete" == 0 ]] || return 0
  echo 'Cutover failed; restoring Heather as the sole MimiMacro service owner.' >&2
  tailscale ssh "$NEW_HOST" 'tailscale serve --service=svc:mimimacro --https=443 off >/dev/null 2>&1 || true; tailscale serve drain svc:mimimacro >/dev/null 2>&1 || true' || true
  "$ROOT/scripts/tailscale/ts-serve-on-host.sh" "$OLD_HOST" "$SERVICE" "$PORT" http tailscale-ssh || true
}
trap rollback ERR

# Never advertise both hosts simultaneously.
tailscale ssh "$OLD_HOST" 'tailscale serve --service=svc:mimimacro --https=443 off >/dev/null 2>&1 || true; tailscale serve drain svc:mimimacro >/dev/null 2>&1 || true'
"$ROOT/scripts/tailscale/ts-policy-sync.py" --service "$SERVICE" --apply
"$ROOT/scripts/tailscale/ts-service-ensure.py" "$SERVICE" 443 --comment 'Private MimiMacro Hub on dedicated Petunia LXC'
"$ROOT/scripts/tailscale/ts-serve-on-host.sh" "$NEW_HOST" "$SERVICE" "$PORT" http tailscale-ssh
"$ROOT/hosts/petunia/services/mimimacro/check-publication.sh"
cutover_complete=1
trap - ERR
printf '%s\n' 'MimiMacro stable service cut over to Petunia; Heather is drained and retained only for rollback.'
