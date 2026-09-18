#!/usr/bin/env bash
set -euo pipefail

REQUIRE_TIMER_ACTIVE="${MIMIJOB_REQUIRE_TIMER_ACTIVE:-1}"
[[ "$REQUIRE_TIMER_ACTIVE" == 0 || "$REQUIRE_TIMER_ACTIVE" == 1 ]] || { echo "invalid MIMIJOB_REQUIRE_TIMER_ACTIVE" >&2; exit 2; }

tailscale ssh root@jonquil "REQUIRE_TIMER_ACTIVE='$REQUIRE_TIMER_ACTIVE' bash -s" <<'REMOTE'
set -euo pipefail
# shellcheck disable=SC1091
source /etc/mimijob/mimijob-restic-backup.env
export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG
[[ "$RESTIC_REPOSITORY" == rclone:gdrive_capsule:mimijob ]]
[[ "$BACKUP_SOURCE" == /var/lib/mimijob-backup/source ]]
[[ "$KEEP_DAILY" == 7 && "$KEEP_WEEKLY" == 4 ]]
[[ "$(stat -c %a "$RESTIC_PASSWORD_FILE")" == 600 ]]
[[ "$(stat -c %a "$RCLONE_CONFIG")" == 600 ]]
systemctl is-active --quiet mimijob.service
if [[ "$REQUIRE_TIMER_ACTIVE" == 1 ]]; then
  systemctl is-enabled --quiet mimijob-restic-backup.timer
  systemctl is-active --quiet mimijob-restic-backup.timer
else
  ! systemctl is-active --quiet mimijob-restic-backup.timer
fi
[[ "$(systemctl show -p Result --value mimijob-restic-backup.service)" == success ]]
[[ -s /var/lib/mimijob-backup/last-success.json ]]
latest="$(restic snapshots --latest 1 --host jonquil --tag mimijob --json)"
jq -e 'length == 1 and .[0].id != null and (.[] | .tags | index("pocketbase"))' <<<"$latest" >/dev/null
[[ "$(jq -r '.[0].id' <<<"$latest")" == "$(jq -r '.id' /var/lib/mimijob-backup/last-success.json)" ]]
python3 - "$latest" <<'PY'
from datetime import datetime, timezone
import json, sys
stamp = datetime.fromisoformat(json.loads(sys.argv[1])[0]["time"].replace("Z", "+00:00"))
age = datetime.now(timezone.utc) - stamp
assert age.total_seconds() < 36 * 3600, f"latest backup is stale: {age}"
PY
/usr/local/libexec/mimijob-validate-restored-backup "$BACKUP_SOURCE"
REMOTE
printf 'Jonquil Mimijob encrypted backup check passed.\n'
