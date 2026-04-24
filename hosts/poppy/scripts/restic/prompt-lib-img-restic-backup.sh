#!/usr/bin/env bash
# prompt-lib-img-restic-backup.sh — backup prompt-lib-img local DB/files via restic
set -euo pipefail

export RESTIC_PASSWORD
RESTIC_PASSWORD="$(grep '^RESTIC_PASSWORD=' /root/.config/restic/env | tr -d "'" | cut -d= -f2)"

REPO="rclone:gdrive_capsule:prompt-lib-img"
SOURCE="/root/apps/prompt-lib-img/.local"
LOG="/var/log/prompt-lib-img-restic-backup.log"
KEEP_DAYS=7

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "${LOG}"; }

log "=== Prompt-lib-img restic backup started ==="

if [[ ! -d "${SOURCE}" ]]; then
  log "[ERROR] Source path not found: ${SOURCE}"
  exit 1
fi

if ! restic snapshots --repo "${REPO}" >/dev/null 2>&1; then
  log "[INFO] Restic repo not found, initializing: ${REPO}"
  restic init --repo "${REPO}" 2>&1 | tee -a "${LOG}"
fi

if restic backup "${SOURCE}" \
  --repo "${REPO}" \
  --host poppy \
  --tag prompt-lib-img \
  2>&1 | tee -a "${LOG}"; then
  log "[OK] Backup complete"
else
  log "[ERROR] Backup failed"
  exit 1
fi

if restic forget \
  --repo "${REPO}" \
  --keep-daily "${KEEP_DAYS}" \
  --prune \
  2>&1 | tee -a "${LOG}"; then
  log "[OK] Prune complete"
else
  log "[WARN] Prune failed"
fi

log "=== Prompt-lib-img restic backup done ==="
