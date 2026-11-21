#!/usr/bin/env bash
set -euo pipefail
REQUIRE_TIMER_ACTIVE="${TSIDP_REQUIRE_TIMER_ACTIVE:-1}"
[[ "$REQUIRE_TIMER_ACTIVE" == 0 || "$REQUIRE_TIMER_ACTIVE" == 1 ]] || { echo 'invalid TSIDP_REQUIRE_TIMER_ACTIVE' >&2; exit 2; }

ssh -o BatchMode=yes -o ConnectTimeout=10 root@campion "REQUIRE_TIMER_ACTIVE=$REQUIRE_TIMER_ACTIVE bash -s" <<'REMOTE'
set -euo pipefail
set -a
# shellcheck disable=SC1091
source /etc/tsidp-backup/tsidp-restic-backup.env
set +a
[[ "$RESTIC_REPOSITORY" == rclone:gdrive_capsule:tsidp ]]
[[ "$(stat -c %a "$RESTIC_PASSWORD_FILE")" == 600 && "$(stat -c %a "$RCLONE_CONFIG")" == 600 ]]
systemctl is-active --quiet campion-tsidp
if [[ "$REQUIRE_TIMER_ACTIVE" == 1 ]]; then
  systemctl is-enabled --quiet tsidp-restic-backup.timer
  systemctl is-active --quiet tsidp-restic-backup.timer
fi
[[ "$(systemctl show -p Result --value tsidp-restic-backup.service)" == success ]]
latest="$(restic snapshots --latest 1 --host campion --tag tsidp --json)"
[[ "$(jq -r '.[0].id' <<<"$latest")" == "$(jq -r .id /var/lib/tsidp-backup/last-success.json)" ]]
python3 - "$latest" <<'PY'
from datetime import datetime, timezone
import json, sys
stamp = datetime.fromisoformat(json.loads(sys.argv[1])[0]["time"].replace("Z", "+00:00"))
assert (datetime.now(timezone.utc) - stamp).total_seconds() < 36 * 3600, "latest tsidp backup is stale"
PY
REMOTE
echo 'Campion tsidp encrypted backup, timer and latest snapshot checks passed.'
