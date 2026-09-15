#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
case "$MODE" in
  dry-run)
    cat <<'PLAN'
DRY RUN: restore the latest encrypted Mimihome snapshot beneath /var/tmp on Heather, validate every file checksum and SQLite fact, start the restored PocketBase with an empty migrations directory on 127.0.0.1:18090, verify health, then remove the plaintext restore.

Production /var/lib/mimihome/pocketbase, mimihome.service and Tailscale state are not changed.
PLAN
    exit 0 ;;
  apply) ;;
  *) echo "usage: $0 [dry-run|apply] [MIMIHOME-RESTORE-SMOKE-HEATHER]" >&2; exit 2 ;;
esac
[[ "$CONFIRMATION" == MIMIHOME-RESTORE-SMOKE-HEATHER ]] || { echo "exact confirmation required: MIMIHOME-RESTORE-SMOKE-HEATHER" >&2; exit 2; }

started="$(date +%s)"
tailscale ssh root@heather 'bash -s' <<'REMOTE'
set -euo pipefail
# shellcheck disable=SC1091
source /etc/mimihome/mimihome-restic-backup.env
export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG
command -v restic >/dev/null
[[ -x /usr/local/libexec/mimihome-validate-restored-backup ]]
production_pid="$(systemctl show -p MainPID --value mimihome.service)"
production_inode="$(stat -c %i /var/lib/mimihome/pocketbase/data.db)"
[[ "$production_pid" != 0 ]]
systemctl is-active --quiet mimihome.service
! ss -ltnH '( sport = :18090 )' | grep -q .

restore_root="$(mktemp -d /var/tmp/mimihome-restore-smoke.XXXXXX)"
smoke_pid=""
cleanup() {
  if [[ -n "$smoke_pid" ]]; then
    kill "$smoke_pid" >/dev/null 2>&1 || true
    wait "$smoke_pid" >/dev/null 2>&1 || true
  fi
  rm -rf "$restore_root"
}
trap cleanup EXIT

snapshot_json="$(restic snapshots --latest 1 --host heather --tag mimihome --json)"
snapshot_id="$(jq -er '.[0].id' <<<"$snapshot_json")"
restic restore "$snapshot_id" --target "$restore_root"
restored_source="$restore_root/var/lib/mimihome-backup/source"
/usr/local/libexec/mimihome-validate-restored-backup "$restored_source"
install -d -m 0700 -o mimihome -g mimihome "$restore_root/empty-migrations"
chown -R mimihome:mimihome "$restore_root"
runuser -u mimihome -- /opt/infra/mimihome/bin/pocketbase serve \
  --dir="$restored_source/pocketbase" \
  --migrationsDir="$restore_root/empty-migrations" \
  --automigrate=false \
  --http=127.0.0.1:18090 \
  >"$restore_root/pocketbase.log" 2>&1 &
smoke_pid=$!
healthy=0
for _ in $(seq 1 60); do
  if curl -fsS --max-time 2 http://127.0.0.1:18090/api/health >/dev/null 2>&1; then healthy=1; break; fi
  sleep 0.5
done
if [[ "$healthy" != 1 ]]; then cat "$restore_root/pocketbase.log" >&2; exit 1; fi
curl -fsS --max-time 5 http://127.0.0.1:18090/api/health | jq -e '.code == 200' >/dev/null
kill "$smoke_pid"
wait "$smoke_pid" 2>/dev/null || true
smoke_pid=""

systemctl is-active --quiet mimihome.service
[[ "$(systemctl show -p MainPID --value mimihome.service)" == "$production_pid" ]]
[[ "$(stat -c %i /var/lib/mimihome/pocketbase/data.db)" == "$production_inode" ]]
[[ "$(ss -ltnH '( sport = :8090 )' | grep -c .)" == 1 ]]
! ss -ltnH '( sport = :18090 )' | grep -q .
proof="$(mktemp /var/lib/mimihome-backup/.restore-smoke-success.XXXXXX)"
jq -nc --arg snapshot_id "$snapshot_id" --arg completed_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  '{snapshot_id:$snapshot_id,completed_at:$completed_at,production_unchanged:true}' >"$proof"
chmod 0600 "$proof"
mv -f "$proof" /var/lib/mimihome-backup/restore-smoke-success.json
printf 'restore smoke OK snapshot=%s production_pid=%s\n' "${snapshot_id:0:12}" "$production_pid"
REMOTE
printf 'Heather isolated restore rehearsal completed in %ss; production data was not replaced.\n' "$(( $(date +%s) - started ))"
