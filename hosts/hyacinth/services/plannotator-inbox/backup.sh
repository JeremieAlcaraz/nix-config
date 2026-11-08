#!/usr/bin/env bash
set -euo pipefail
source /etc/hyacinth/hermes-runtime-restic-backup.env
[[ "$RESTIC_REPOSITORY" == 'rclone:gdrive_crocus:hyacinth-hermes-runtime' ]] || { echo 'Unexpected backup repository' >&2; exit 1; }
[[ -s "$RESTIC_PASSWORD_FILE" && -s "$RCLONE_CONFIG" ]] || { echo 'Backup credentials unavailable' >&2; exit 1; }
export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG XDG_CACHE_HOME
restic snapshots --no-lock --tag hermes-gateway >/dev/null
restic backup /root/.plannotator --host hyacinth --tag hyacinth --tag plannotator-inbox --tag crocus
