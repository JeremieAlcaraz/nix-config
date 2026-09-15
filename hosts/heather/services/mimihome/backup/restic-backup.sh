#!/usr/bin/env bash
set -euo pipefail

ENV_FILE="${MIMIHOME_BACKUP_ENV_FILE:-/etc/mimihome/mimihome-restic-backup.env}"
[[ -r "$ENV_FILE" ]] || { echo "missing backup environment: $ENV_FILE" >&2; exit 1; }
# shellcheck disable=SC1090
source "$ENV_FILE"

: "${RESTIC_REPOSITORY:?missing RESTIC_REPOSITORY}"
: "${RESTIC_PASSWORD_FILE:?missing RESTIC_PASSWORD_FILE}"
: "${RCLONE_CONFIG:?missing RCLONE_CONFIG}"
: "${BACKUP_SOURCE:?missing BACKUP_SOURCE}"
: "${KEEP_DAILY:?missing KEEP_DAILY}"
: "${KEEP_WEEKLY:?missing KEEP_WEEKLY}"
[[ "$RESTIC_REPOSITORY" == rclone:gdrive_capsule:mimihome ]] || { echo "unexpected Restic repository" >&2; exit 2; }
[[ "$BACKUP_SOURCE" == /var/lib/mimihome-backup/source ]] || { echo "unexpected backup source" >&2; exit 2; }
[[ "$KEEP_DAILY" =~ ^[1-9][0-9]*$ && "$KEEP_WEEKLY" =~ ^[1-9][0-9]*$ ]] || { echo "invalid retention" >&2; exit 2; }
[[ -s "$RESTIC_PASSWORD_FILE" ]] || { echo "missing Restic password file" >&2; exit 1; }
[[ -s "$RCLONE_CONFIG" ]] || { echo "missing rclone configuration" >&2; exit 1; }
[[ -s "$BACKUP_SOURCE/manifest.json" ]] || { echo "missing prepared backup manifest" >&2; exit 1; }
command -v restic >/dev/null
command -v rclone >/dev/null

export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG XDG_CACHE_HOME
if ! restic snapshots --no-lock --host heather --tag mimihome >/dev/null 2>&1; then
  if rclone lsf gdrive_capsule:mimihome --files-only 2>/dev/null | grep -Fxq config; then
    echo "Restic repository exists but cannot be opened; refusing to initialize" >&2
    exit 1
  fi
  restic init
fi

restic backup "$BACKUP_SOURCE" --host heather --tag mimihome --tag pocketbase --tag daisy
restic forget --host heather --tag mimihome --keep-daily "$KEEP_DAILY" --keep-weekly "$KEEP_WEEKLY" --prune
latest_json="$(restic snapshots --latest 1 --host heather --tag mimihome --json)"
jq -e 'length == 1 and .[0].id != null' <<<"$latest_json" >/dev/null
install -d -m 0700 /var/lib/mimihome-backup
tmp="$(mktemp /var/lib/mimihome-backup/.last-success.XXXXXX)"
trap 'rm -f "$tmp"' EXIT
jq '.[0] | {id,time,hostname,tags,paths}' <<<"$latest_json" >"$tmp"
chmod 0600 "$tmp"
mv -f "$tmp" /var/lib/mimihome-backup/last-success.json
trap - EXIT
restic snapshots --latest 1 --host heather --tag mimihome
