#!/usr/bin/env bash
set -euo pipefail

CONFIRMATION="${1:-}"
[[ "$CONFIRMATION" == MIMIHOME-BACKUP-TIMER-HEATHER ]] || { echo "exact confirmation required: MIMIHOME-BACKUP-TIMER-HEATHER" >&2; exit 2; }

tailscale ssh root@heather 'bash -s' <<'REMOTE'
set -euo pipefail
# shellcheck disable=SC1091
source /etc/mimihome/mimihome-restic-backup.env
export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG
[[ -s /var/lib/mimihome-backup/last-success.json ]]
[[ -s /var/lib/mimihome-backup/restore-smoke-success.json ]]
latest="$(restic snapshots --latest 1 --host heather --tag mimihome --json)"
latest_id="$(jq -er '.[0].id' <<<"$latest")"
[[ "$latest_id" == "$(jq -r '.id' /var/lib/mimihome-backup/last-success.json)" ]]
[[ "$latest_id" == "$(jq -r '.snapshot_id' /var/lib/mimihome-backup/restore-smoke-success.json)" ]]
systemctl enable --now mimihome-restic-backup.timer
systemctl is-enabled --quiet mimihome-restic-backup.timer
systemctl is-active --quiet mimihome-restic-backup.timer
systemctl list-timers mimihome-restic-backup.timer --no-pager
REMOTE
