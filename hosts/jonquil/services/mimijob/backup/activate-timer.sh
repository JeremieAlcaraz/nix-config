#!/usr/bin/env bash
set -euo pipefail

CONFIRMATION="${1:-}"
[[ "$CONFIRMATION" == MIMIJOB-BACKUP-TIMER-JONQUIL ]] || { echo "exact confirmation required: MIMIJOB-BACKUP-TIMER-JONQUIL" >&2; exit 2; }

tailscale ssh root@jonquil 'bash -s' <<'REMOTE'
set -euo pipefail
# shellcheck disable=SC1091
source /etc/mimijob/mimijob-restic-backup.env
export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG
[[ -s /var/lib/mimijob-backup/last-success.json ]]
[[ -s /var/lib/mimijob-backup/restore-smoke-success.json ]]
latest="$(restic snapshots --latest 1 --host jonquil --tag mimijob --json)"
latest_id="$(jq -er '.[0].id' <<<"$latest")"
[[ "$latest_id" == "$(jq -r '.id' /var/lib/mimijob-backup/last-success.json)" ]]
[[ "$latest_id" == "$(jq -r '.snapshot_id' /var/lib/mimijob-backup/restore-smoke-success.json)" ]]
systemctl enable --now mimijob-restic-backup.timer
systemctl is-enabled --quiet mimijob-restic-backup.timer
systemctl is-active --quiet mimijob-restic-backup.timer
systemctl list-timers mimijob-restic-backup.timer --no-pager
REMOTE
