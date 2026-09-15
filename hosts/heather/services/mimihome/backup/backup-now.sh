#!/usr/bin/env bash
set -euo pipefail

CONFIRMATION="${1:-}"
[[ "$CONFIRMATION" == MIMIHOME-BACKUP-NOW-HEATHER ]] || { echo "exact confirmation required: MIMIHOME-BACKUP-NOW-HEATHER" >&2; exit 2; }

tailscale ssh root@heather 'bash -s' <<'REMOTE'
set -euo pipefail
systemctl is-active --quiet mimihome.service
! systemctl is-active --quiet mimihome-restic-backup.service
systemctl start mimihome-restic-backup.service
[[ "$(systemctl show -p Result --value mimihome-restic-backup.service)" == success ]]
# shellcheck disable=SC1091
source /etc/mimihome/mimihome-restic-backup.env
export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG
latest="$(restic snapshots --latest 1 --host heather --tag mimihome --json)"
jq -e 'length == 1 and .[0].id != null and (.[] | .tags | index("pocketbase"))' <<<"$latest" >/dev/null
restic check --read-data-subset=100%
restic forget --host heather --tag mimihome --keep-daily "$KEEP_DAILY" --keep-weekly "$KEEP_WEEKLY" --dry-run >/dev/null
jq -c '.[0] | {id:(.id[0:12]),time,hostname,tags,paths}' <<<"$latest"
REMOTE
