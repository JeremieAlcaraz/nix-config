#!/usr/bin/env bash
set -euo pipefail
# shellcheck disable=SC1091
source /etc/mimirelation/mimirelation-restic-backup.conf
export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG HOME XDG_CACHE_HOME
[[ "$RESTIC_REPOSITORY" = rclone:gdrive_capsule:mimirelation ]]
[[ -s "$BACKUP_SOURCE/mimirelation-pocketbase.tar.gz" ]]
if ! restic snapshots --no-lock --host jasmine --tag mimirelation >/dev/null 2>&1; then
  if rclone lsf gdrive_capsule:mimirelation --files-only 2>/dev/null | grep -Fxq config; then echo 'existing repository cannot be opened' >&2; exit 1; fi
  restic init
fi
restic backup "$BACKUP_SOURCE" --host jasmine --tag mimirelation --tag pocketbase
restic forget --host jasmine --tag mimirelation --keep-daily "$KEEP_DAILY" --keep-weekly "$KEEP_WEEKLY" --prune
restic snapshots --latest 1 --host jasmine --tag mimirelation --json > /var/lib/mimirelation-backup/last-success.json
chmod 0600 /var/lib/mimirelation-backup/last-success.json
