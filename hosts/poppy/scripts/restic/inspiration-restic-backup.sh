#!/usr/bin/env bash
# inspiration-restic-backup.sh — backup current moodboard runtime into the future inspiration repo
#
# Migration note: during the moodboard -> inspiration transition, the live runtime
# still lives in /root/apps/moodboard. This script intentionally writes to the
# already copied/validated repo rclone:gdrive_capsule:inspiration, but is not
# wired to a timer until the backup cutover is explicitly approved.
set -euo pipefail

export RESTIC_PASSWORD
RESTIC_PASSWORD="$(grep '^RESTIC_PASSWORD=' /root/.config/restic/env | tr -d "'" | cut -d= -f2)"

REPO="rclone:gdrive_capsule:inspiration"
SOURCE="${INSPIRATION_SOURCE:-/root/apps/moodboard}"
LOG="/var/log/inspiration-restic-backup.log"
KEEP_DAYS=7

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "${LOG}"; }

log "=== Inspiration restic backup started ==="
log "Source: ${SOURCE}"
log "Repo: ${REPO}"

if restic backup "${SOURCE}" \
  --repo "${REPO}" \
  --host poppy \
  --tag inspiration \
  --tag moodboard-rename \
  --exclude="*/node_modules" \
  --exclude="*/.cache" \
  --exclude="*.log" \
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

log "=== Inspiration restic backup done ==="
