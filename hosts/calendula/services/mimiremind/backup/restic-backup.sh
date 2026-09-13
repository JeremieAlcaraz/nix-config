#!/usr/bin/env bash
set -euo pipefail

ENV_FILE="${CALENDULA_BACKUP_ENV_FILE:-/etc/calendula/reminderd-restic-backup.env}"
[[ -r "$ENV_FILE" ]] || { echo "missing backup environment: $ENV_FILE" >&2; exit 1; }
# shellcheck disable=SC1090
source "$ENV_FILE"

: "${RESTIC_REPOSITORY:?missing RESTIC_REPOSITORY}"
: "${RESTIC_PASSWORD_FILE:?missing RESTIC_PASSWORD_FILE}"
: "${RCLONE_CONFIG:?missing RCLONE_CONFIG}"
: "${BACKUP_SOURCE:?missing BACKUP_SOURCE}"
: "${LIVE_DATABASE:?missing LIVE_DATABASE}"
: "${KEEP_DAILY:?missing KEEP_DAILY}"

[[ "$RESTIC_REPOSITORY" == "rclone:gdrive_crocus:calendula-reminderd" ]] || {
  echo "refusing unexpected Restic repository" >&2
  exit 2
}
[[ "$BACKUP_SOURCE" == "/var/lib/calendula-backup/reminderd" ]] || {
  echo "refusing unexpected backup source" >&2
  exit 2
}
[[ "$KEEP_DAILY" =~ ^[1-9][0-9]*$ ]] || { echo "invalid KEEP_DAILY" >&2; exit 2; }
[[ -s "$RESTIC_PASSWORD_FILE" ]] || { echo "missing Restic password file" >&2; exit 1; }
[[ -s "$RCLONE_CONFIG" ]] || { echo "missing rclone configuration" >&2; exit 1; }

command -v restic >/dev/null || { echo "restic is not installed" >&2; exit 1; }
command -v rclone >/dev/null || { echo "rclone is not installed" >&2; exit 1; }

export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG
/usr/local/libexec/calendula-prepare-backup \
  --database "$LIVE_DATABASE" \
  --destination "$BACKUP_SOURCE"

if ! restic snapshots --no-lock --tag calendula --tag reminderd >/dev/null 2>&1; then
  if rclone lsf "gdrive_crocus:calendula-reminderd/config" >/dev/null 2>&1; then
    echo "Restic repository exists but cannot be opened; refusing to initialize" >&2
    exit 1
  fi
  restic init
fi

restic backup "$BACKUP_SOURCE" \
  --host calendula \
  --tag calendula \
  --tag reminderd \
  --tag crocus

restic forget \
  --host calendula \
  --tag calendula \
  --tag reminderd \
  --keep-daily "$KEEP_DAILY" \
  --prune

restic snapshots --latest 1 --host calendula --tag calendula --tag reminderd
