#!/usr/bin/env bash
set -euo pipefail

HOST="${MIMIFIT_HOST:-anemone}"
REQUIRE_TIMER_ACTIVE="${MIMIFIT_REQUIRE_TIMER_ACTIVE:-1}"
[[ "$REQUIRE_TIMER_ACTIVE" = 0 || "$REQUIRE_TIMER_ACTIVE" = 1 ]] || { echo "invalid MIMIFIT_REQUIRE_TIMER_ACTIVE" >&2; exit 2; }
log() { printf '[anemone-mimifit-backup-check] %s\n' "$*"; }
log "checking encrypted off-host backup on $HOST"

tailscale ssh "root@$HOST" "REQUIRE_TIMER_ACTIVE='$REQUIRE_TIMER_ACTIVE' bash -s" <<'REMOTE'
set -euo pipefail
ENV_FILE=/etc/mimifit/mimifit-restic-backup.env
[[ -r "$ENV_FILE" ]]
# shellcheck disable=SC1090
source "$ENV_FILE"
export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG
[[ "$RESTIC_REPOSITORY" = "rclone:gdrive_capsule:mimifit" ]]
[[ "$BACKUP_SOURCE" = "/var/lib/mimifit-backup/source" ]]
[[ "$KEEP_DAILY" = 7 ]]
[[ "$KEEP_WEEKLY" = 4 ]]
[[ "$(stat -c %a "$RESTIC_PASSWORD_FILE")" = 600 ]]
[[ -s "$RCLONE_CONFIG" ]]
systemctl is-enabled --quiet mimifit-restic-backup.timer
if [[ "$REQUIRE_TIMER_ACTIVE" = 1 ]]; then
  systemctl is-active --quiet mimifit-restic-backup.timer
fi
systemctl is-active --quiet mimifit-pocketbase.service
[[ "$(systemctl show -p Result --value mimifit-restic-backup.service)" = success ]]
[[ -s /var/lib/mimifit-backup/last-success.json ]]
latest="$(restic snapshots --latest 1 --host anemone --tag mimifit --json)"
jq -e 'length == 1 and .[0].id != null and (.[] | .tags | index("pocketbase"))' <<<"$latest" >/dev/null
snapshot_id="$(jq -r '.[0].id' <<<"$latest")"
recorded_id="$(jq -r '.id' /var/lib/mimifit-backup/last-success.json)"
[[ "$snapshot_id" = "$recorded_id" ]]
snapshot_time="$(jq -r '.[0].time' <<<"$latest")"
jq -nc --arg snapshot_id "$snapshot_id" --arg snapshot_time "$snapshot_time" \
  '{snapshot_id:$snapshot_id,snapshot_time:$snapshot_time}'
python3 - "$latest" <<'PY'
from datetime import datetime, timezone
import json, sys
snapshots = json.loads(sys.argv[1])
stamp = datetime.fromisoformat(snapshots[0]["time"].replace("Z", "+00:00"))
age = datetime.now(timezone.utc) - stamp
assert age.total_seconds() < 36 * 3600, f"latest backup is stale: {age}"
PY
/usr/local/libexec/mimifit-validate-restored-backup "$BACKUP_SOURCE"
REMOTE

log "OK"
