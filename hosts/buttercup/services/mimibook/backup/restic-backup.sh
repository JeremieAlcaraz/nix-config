#!/usr/bin/env bash
set -euo pipefail

ENV_FILE="${MIMIBOOK_BACKUP_ENV_FILE:-/etc/mimibook/mimibook-restic-backup.conf}"
[[ -r "$ENV_FILE" ]] || { echo "missing backup environment" >&2; exit 1; }
# shellcheck disable=SC1090
source "$ENV_FILE"

: "${RESTIC_REPOSITORY:?}"
: "${RESTIC_PASSWORD_FILE:?}"
: "${RCLONE_CONFIG:?}"
: "${BACKUP_SOURCE:?}"
: "${KEEP_DAILY:?}"
: "${KEEP_WEEKLY:?}"
[[ "$RESTIC_REPOSITORY" = "rclone:gdrive_capsule:mimibook" ]] || { echo "unexpected Restic repository" >&2; exit 2; }
[[ "$BACKUP_SOURCE" = "/var/lib/mimibook-backup/source" ]] || { echo "unexpected backup source" >&2; exit 2; }
[[ -s "$RESTIC_PASSWORD_FILE" && -s "$RCLONE_CONFIG" && -s "$BACKUP_SOURCE/manifest.json" ]] || { echo "incomplete backup prerequisites" >&2; exit 1; }
command -v restic >/dev/null
command -v rclone >/dev/null
export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG

if ! restic snapshots --no-lock --host buttercup --tag mimibook >/dev/null 2>&1; then
  if rclone lsf gdrive_capsule:mimibook --files-only 2>/dev/null | grep -Fxq config; then
    echo "Restic repository exists but cannot be opened; refusing to initialize" >&2
    exit 1
  fi
  restic init
fi
restic backup "$BACKUP_SOURCE" --host buttercup --tag mimibook --tag review-core
restic forget --host buttercup --tag mimibook --keep-daily "$KEEP_DAILY" --keep-weekly "$KEEP_WEEKLY" --prune
latest="$(restic snapshots --latest 1 --host buttercup --tag mimibook --json)"
jq -e 'length == 1 and .[0].id != null' <<<"$latest" >/dev/null
tmp="$(mktemp /var/lib/mimibook-backup/.last-success.XXXXXX)"
trap 'rm -f "$tmp"' EXIT
jq '.[0] | {id,time,hostname,tags,paths}' <<<"$latest" >"$tmp"
chmod 0600 "$tmp"
mv "$tmp" /var/lib/mimibook-backup/last-success.json
trap - EXIT
