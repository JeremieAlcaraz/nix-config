#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
HOST="anemone"
case "$MODE" in
  dry-run)
    cat <<'PLAN'
DRY RUN: restore the latest encrypted MimiFit snapshot into a temporary path on Anemone, validate every file checksum and SQLite fact from the manifest, start a temporary loopback-only PocketBase on port 18090, verify HTTP health, then remove the restored plaintext tree.

Production /var/lib/mimifit/pb_data, the active release, service and Tailscale publication would not be changed.
PLAN
    exit 0
    ;;
  apply) ;;
  *) echo "usage: $0 [dry-run|apply] [anemone]" >&2; exit 2 ;;
esac
[[ "$CONFIRMATION" = anemone ]] || {
  echo "apply requires exact confirmation: $0 apply anemone" >&2
  exit 2
}

started="$(date +%s)"
tailscale ssh "root@$HOST" 'bash -s' <<'REMOTE'
set -euo pipefail
ENV_FILE=/etc/mimifit/mimifit-restic-backup.env
[[ -r "$ENV_FILE" ]] || { echo "missing backup environment" >&2; exit 1; }
# shellcheck disable=SC1090
source "$ENV_FILE"
export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG
[[ "$RESTIC_REPOSITORY" = "rclone:gdrive_capsule:mimifit" ]]
[[ -s "$RESTIC_PASSWORD_FILE" ]]
[[ -s "$RCLONE_CONFIG" ]]
command -v restic >/dev/null
command -v curl >/dev/null
[[ -x /usr/local/libexec/mimifit-validate-restored-backup ]]
[[ -r /etc/mimifit/pocketbase-encryption.env ]]
# shellcheck disable=SC1091
source /etc/mimifit/pocketbase-encryption.env
export MIMIFIT_POCKETBASE_ENCRYPTION_KEY
[[ ${#MIMIFIT_POCKETBASE_ENCRYPTION_KEY} = 32 ]]

production_pid="$(systemctl show -p MainPID --value mimifit-pocketbase.service)"
production_release="$(readlink -f /opt/mimifit/current)"
production_inode="$(stat -c %i /var/lib/mimifit/pb_data/data.db)"
[[ "$production_pid" != 0 ]]
systemctl is-active --quiet mimifit-pocketbase.service
! ss -ltnH '( sport = :18090 )' | grep -q .

restore_root="$(mktemp -d /var/tmp/mimifit-restore-smoke.XXXXXX)"
smoke_pid=""
cleanup() {
  if [[ -n "$smoke_pid" ]]; then
    kill "$smoke_pid" >/dev/null 2>&1 || true
    wait "$smoke_pid" >/dev/null 2>&1 || true
  fi
  rm -rf "$restore_root"
}
trap cleanup EXIT

snapshot_json="$(restic snapshots --latest 1 --host anemone --tag mimifit --json)"
snapshot_id="$(jq -er '.[0].id' <<<"$snapshot_json")"
restic restore "$snapshot_id" --target "$restore_root"
restored_source="$restore_root/var/lib/mimifit-backup/source"
/usr/local/libexec/mimifit-validate-restored-backup "$restored_source"

chown -R mimifit:mimifit "$restore_root"
chmod 0755 "$restore_root" "$restore_root/var" "$restore_root/var/lib" "$restore_root/var/lib/mimifit-backup"
runuser -u mimifit -- "$production_release/pocketbase" serve \
  --dir="$restored_source/pb_data" \
  --migrationsDir="$production_release/pb_migrations" \
  --hooksDir="$production_release/pb_hooks" \
  --automigrate=false \
  --encryptionEnv=MIMIFIT_POCKETBASE_ENCRYPTION_KEY \
  --dev=false \
  --http=127.0.0.1:18090 \
  >"$restore_root/pocketbase.log" 2>&1 &
smoke_pid=$!
healthy=0
for _ in $(seq 1 60); do
  if curl -fsS --max-time 2 http://127.0.0.1:18090/api/health >/dev/null 2>&1; then
    healthy=1
    break
  fi
  sleep 0.5
done
if [[ "$healthy" != 1 ]]; then
  cat "$restore_root/pocketbase.log" >&2
  exit 1
fi
curl -fsS --max-time 10 http://127.0.0.1:18090/api/health | jq -e '.code == 200' >/dev/null
settings_value="$(sqlite3 "$restored_source/pb_data/data.db" "SELECT value FROM _params WHERE id='settings';")"
! jq -e . >/dev/null 2>&1 <<<"$settings_value"
[[ "$(sqlite3 "$restored_source/pb_data/data.db" 'SELECT count(*) FROM users;')" = 0 ]]
[[ "$(sqlite3 "$restored_source/pb_data/data.db" "SELECT count(*) FROM _migrations WHERE file='1785167751_sparse_catalog_media.js';")" = 1 ]]

kill "$smoke_pid"
wait "$smoke_pid" 2>/dev/null || true
smoke_pid=""

systemctl is-active --quiet mimifit-pocketbase.service
[[ "$(systemctl show -p MainPID --value mimifit-pocketbase.service)" = "$production_pid" ]]
[[ "$(readlink -f /opt/mimifit/current)" = "$production_release" ]]
[[ "$(stat -c %i /var/lib/mimifit/pb_data/data.db)" = "$production_inode" ]]
[[ "$(ss -ltnH '( sport = :8090 )' | grep -c .)" = 1 ]]
! ss -ltnH '( sport = :18090 )' | grep -q .
printf 'restore smoke OK snapshot=%s production_pid=%s\n' "${snapshot_id:0:12}" "$production_pid"
REMOTE
elapsed="$(( $(date +%s) - started ))"
printf 'Anemone isolated restore rehearsal completed in %ss; production state was not replaced.\n' "$elapsed"
