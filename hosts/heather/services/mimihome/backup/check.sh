#!/usr/bin/env bash
set -euo pipefail

REQUIRE_TIMER_ACTIVE="${MIMIHOME_REQUIRE_TIMER_ACTIVE:-1}"
[[ "$REQUIRE_TIMER_ACTIVE" == 0 || "$REQUIRE_TIMER_ACTIVE" == 1 ]] || { echo "invalid MIMIHOME_REQUIRE_TIMER_ACTIVE" >&2; exit 2; }

tailscale ssh root@heather "REQUIRE_TIMER_ACTIVE='$REQUIRE_TIMER_ACTIVE' bash -s" <<'REMOTE'
set -euo pipefail
# shellcheck disable=SC1091
source /etc/mimihome/mimihome-restic-backup.env
export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG
[[ "$RESTIC_REPOSITORY" == rclone:gdrive_capsule:mimihome ]]
[[ "$BACKUP_SOURCE" == /var/lib/mimihome-backup/source ]]
[[ "$KEEP_DAILY" == 7 && "$KEEP_WEEKLY" == 4 ]]
[[ "$(stat -c %a "$RESTIC_PASSWORD_FILE")" == 600 ]]
[[ "$(stat -c %a "$RCLONE_CONFIG")" == 600 ]]
systemctl is-active --quiet mimihome.service
systemctl is-enabled --quiet mimihome-restic-backup.timer
if [[ "$REQUIRE_TIMER_ACTIVE" == 1 ]]; then systemctl is-active --quiet mimihome-restic-backup.timer; fi
[[ "$(systemctl show -p Result --value mimihome-restic-backup.service)" == success ]]
[[ -s /var/lib/mimihome-backup/last-success.json ]]
latest="$(restic snapshots --latest 1 --host heather --tag mimihome --json)"
jq -e 'length == 1 and .[0].id != null and (.[] | .tags | index("pocketbase"))' <<<"$latest" >/dev/null
[[ "$(jq -r '.[0].id' <<<"$latest")" == "$(jq -r '.id' /var/lib/mimihome-backup/last-success.json)" ]]
python3 - "$latest" <<'PY'
from datetime import datetime, timezone
import json, sys
stamp = datetime.fromisoformat(json.loads(sys.argv[1])[0]["time"].replace("Z", "+00:00"))
age = datetime.now(timezone.utc) - stamp
assert age.total_seconds() < 36 * 3600, f"latest backup is stale: {age}"
PY
/usr/local/libexec/mimihome-validate-restored-backup "$BACKUP_SOURCE"
REMOTE
printf 'Heather Mimihome encrypted backup check passed.\n'
