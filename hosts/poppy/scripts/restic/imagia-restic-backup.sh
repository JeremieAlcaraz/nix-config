#!/usr/bin/env bash
# imagia-restic-backup.sh — backup Imagia local DB/files via restic
#
# Migration note: during the pre-cutover phase, Imagia still runs through the
# legacy prompt-lib-img runtime. The default source is therefore the current
# legacy local data path. Once the dedicated /root/apps/imagia runtime exists,
# update IMAGIA_SOURCE/default source in the runtime cutover task before
# enabling any imagia timer.
set -euo pipefail

export RESTIC_PASSWORD
RESTIC_PASSWORD="$(grep '^RESTIC_PASSWORD=' /root/.config/restic/env | tr -d "'" | cut -d= -f2)"

REPO="rclone:gdrive_capsule:imagia"
SOURCE="${IMAGIA_SOURCE:-/root/apps/prompt-lib-img/.local}"
LOG="/var/log/imagia-restic-backup.log"
KEEP_DAYS=7
RUN_PRUNE="${IMAGIA_RUN_PRUNE:-0}"

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "${LOG}"; }

log "=== Imagia restic backup started ==="
log "Source: ${SOURCE}"
log "Repo: ${REPO}"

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
  --tag imagia \
  --tag prompt-lib-img-rename \
  2>&1 | tee -a "${LOG}"; then
  log "[OK] Backup complete"
else
  log "[ERROR] Backup failed"
  exit 1
fi

if [[ "${RUN_PRUNE}" == "1" ]]; then
  if restic forget \
    --repo "${REPO}" \
    --keep-daily "${KEEP_DAYS}" \
    --prune \
    2>&1 | tee -a "${LOG}"; then
    log "[OK] Prune complete"
  else
    log "[WARN] Prune failed"
  fi
else
  log "[INFO] Prune skipped (set IMAGIA_RUN_PRUNE=1 once timer/cutover is explicitly approved)"
fi

log "=== Imagia restic backup done ==="
