#!/usr/bin/env bash
set -euo pipefail

CONFIRMATION="${1:-}"
[[ "$CONFIRMATION" == MIMIJOB-BACKUP-NOW-JONQUIL ]] || { echo "exact confirmation required: MIMIJOB-BACKUP-NOW-JONQUIL" >&2; exit 2; }

tailscale ssh root@jonquil 'bash -s' <<'REMOTE'
set -euo pipefail
systemctl is-active --quiet mimijob.service
! systemctl is-active --quiet mimijob-restic-backup.service
systemctl start mimijob-restic-backup.service
[[ "$(systemctl show -p Result --value mimijob-restic-backup.service)" == success ]]
# shellcheck disable=SC1091
source /etc/mimijob/mimijob-restic-backup.env
export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG
latest="$(restic snapshots --latest 1 --host jonquil --tag mimijob --json)"
jq -e 'length == 1 and .[0].id != null and (.[] | .tags | index("pocketbase"))' <<<"$latest" >/dev/null
restic check --read-data-subset=100%
restic forget --host jonquil --tag mimijob --keep-daily "$KEEP_DAILY" --keep-weekly "$KEEP_WEEKLY" --dry-run >/dev/null
jq -c '.[0] | {id:(.id[0:12]),time,hostname,tags,paths}' <<<"$latest"
REMOTE
