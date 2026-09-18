#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
case "$MODE" in
  dry-run)
    cat <<'PLAN'
DRY RUN: restore the latest encrypted Mimijob snapshot beneath /var/tmp on Jonquil, validate every file checksum and SQLite fact, start the restored PocketBase with an empty migrations directory on 127.0.0.1:18092, verify health, then remove the plaintext restore.

Production /var/lib/mimijob/pocketbase, mimijob.service and Tailscale state are not changed.
PLAN
    exit 0 ;;
  apply) ;;
  *) echo "usage: $0 [dry-run|apply] [MIMIJOB-RESTORE-SMOKE-JONQUIL]" >&2; exit 2 ;;
esac
[[ "$CONFIRMATION" == MIMIJOB-RESTORE-SMOKE-JONQUIL ]] || { echo "exact confirmation required: MIMIJOB-RESTORE-SMOKE-JONQUIL" >&2; exit 2; }

started="$(date +%s)"
tailscale ssh root@jonquil 'bash -s' <<'REMOTE'
set -euo pipefail
# shellcheck disable=SC1091
source /etc/mimijob/mimijob-restic-backup.env
export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG
command -v restic >/dev/null
[[ -x /usr/local/libexec/mimijob-validate-restored-backup ]]
production_pid="$(systemctl show -p MainPID --value mimijob.service)"
production_inode="$(stat -c %i /var/lib/mimijob/pocketbase/data.db)"
[[ "$production_pid" != 0 ]]
systemctl is-active --quiet mimijob.service
! ss -ltnH '( sport = :18092 )' | grep -q .

restore_root="$(mktemp -d /var/tmp/mimijob-restore-smoke.XXXXXX)"
smoke_pid=""
cleanup() {
  if [[ -n "$smoke_pid" ]]; then
    kill "$smoke_pid" >/dev/null 2>&1 || true
    wait "$smoke_pid" >/dev/null 2>&1 || true
  fi
  rm -rf "$restore_root"
}
trap cleanup EXIT

snapshot_json="$(restic snapshots --latest 1 --host jonquil --tag mimijob --json)"
snapshot_id="$(jq -er '.[0].id' <<<"$snapshot_json")"
restic restore "$snapshot_id" --target "$restore_root"
restored_source="$restore_root/var/lib/mimijob-backup/source"
/usr/local/libexec/mimijob-validate-restored-backup "$restored_source"
install -d -m 0700 -o mimijob -g mimijob "$restore_root/empty-migrations"
chown -R mimijob:mimijob "$restore_root"
runuser -u mimijob -- /opt/infra/mimijob/bin/pocketbase serve \
  --dir="$restored_source/pocketbase" \
  --migrationsDir="$restore_root/empty-migrations" \
  --automigrate=false \
  --http=127.0.0.1:18092 \
  >"$restore_root/pocketbase.log" 2>&1 &
smoke_pid=$!
healthy=0
for _ in $(seq 1 60); do
  if curl -fsS --max-time 2 http://127.0.0.1:18092/api/health >/dev/null 2>&1; then healthy=1; break; fi
  sleep 0.5
done
if [[ "$healthy" != 1 ]]; then cat "$restore_root/pocketbase.log" >&2; exit 1; fi
curl -fsS --max-time 5 http://127.0.0.1:18092/api/health | jq -e '.code == 200' >/dev/null
kill "$smoke_pid"
wait "$smoke_pid" 2>/dev/null || true
smoke_pid=""

systemctl is-active --quiet mimijob.service
[[ "$(systemctl show -p MainPID --value mimijob.service)" == "$production_pid" ]]
[[ "$(stat -c %i /var/lib/mimijob/pocketbase/data.db)" == "$production_inode" ]]
[[ "$(ss -ltnH '( sport = :8092 )' | grep -c .)" == 1 ]]
! ss -ltnH '( sport = :18092 )' | grep -q .
proof="$(mktemp /var/lib/mimijob-backup/.restore-smoke-success.XXXXXX)"
jq -nc --arg snapshot_id "$snapshot_id" --arg completed_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  '{snapshot_id:$snapshot_id,completed_at:$completed_at,production_unchanged:true}' >"$proof"
chmod 0600 "$proof"
mv -f "$proof" /var/lib/mimijob-backup/restore-smoke-success.json
printf 'restore smoke OK snapshot=%s production_pid=%s\n' "${snapshot_id:0:12}" "$production_pid"
REMOTE
printf 'Jonquil isolated restore rehearsal completed in %ss; production data was not replaced.\n' "$(( $(date +%s) - started ))"
