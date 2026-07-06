#!/bin/bash
set -euo pipefail

DEST_SUBPATH="${DEST_SUBPATH:-proxmox}"
SYNC_TIMEOUT="${SYNC_TIMEOUT:-18h}"
LOCK_FILE="${SYNC_LOCK_FILE:-/run/poppy-sync-capsule.lock}"
LOG_FILE="${SYNC_LOG_FILE:-/var/log/rclone-sync.log}"
DEST="gdrive_capsule:${DEST_SUBPATH}"

exec 9>"${LOCK_FILE}"
if ! flock -n 9; then
  echo "[$(date)] [ERROR] Synchro deja en cours (${LOCK_FILE}); skip pour eviter un overlap."
  exit 75
fi

echo "[$(date)] Demarrage de la synchro vers Google Drive (folderID -> ${DEST_SUBPATH}/, timeout=${SYNC_TIMEOUT})..."

if timeout --kill-after=15m "${SYNC_TIMEOUT}" \
  rclone sync /backup-disk "${DEST}" \
    --transfers=2 \
    --checkers=4 \
    --fast-list \
    --stats=5m \
    --stats-one-line \
    --log-level INFO \
    --log-file "${LOG_FILE}"; then
  echo "[$(date)] Synchro terminee."
else
  rc="$?"
  echo "[$(date)] [ERROR] Synchro echouee ou interrompue (rc=${rc}, timeout=${SYNC_TIMEOUT})."
  exit "${rc}"
fi
