#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
case "$MODE" in
  dry-run) echo 'DRY RUN: initialize the dedicated rclone:gdrive_capsule:mimimacro Restic repository only if absent.'; exit 0 ;;
  apply) [[ "$CONFIRMATION" == MIMIMACRO-BACKUP-INIT-PETUNIA ]] || { echo 'exact confirmation required: MIMIMACRO-BACKUP-INIT-PETUNIA' >&2; exit 2; } ;;
  *) echo "usage: $0 [dry-run|apply] [confirmation]" >&2; exit 2 ;;
esac

tailscale ssh root@petunia 'bash -s' <<'REMOTE'
set -euo pipefail
# shellcheck disable=SC1091
source /opt/daisy-apps/mimimacro/restic-backup.env
password_file=/root/.config/restic/password
rclone_config=/root/.config/rclone/rclone.conf
export RESTIC_REPOSITORY="$RESTIC_REPO" RESTIC_PASSWORD_FILE="$password_file" RCLONE_CONFIG="$rclone_config"
if restic snapshots >/dev/null 2>&1; then
  echo 'MimiMacro Restic repository already initialized.'
else
  restic init
fi
REMOTE
