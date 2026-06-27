#!/usr/bin/env bash
# oss-restic-backup.sh — backup OSS Observatory PocketBase data via restic
#
# OSS Observatory stores curation state in a local PocketBase data directory.
# This backup captures only the persistent runtime data under /root/apps/oss/data;
# compose.yml and .env are managed declaratively by infra and restored by apply.
set -euo pipefail

export RESTIC_PASSWORD
RESTIC_PASSWORD="$(grep '^RESTIC_PASSWORD=' /root/.config/restic/env | tr -d "'" | cut -d= -f2-)"

REPO="rclone:gdrive_capsule:oss"
SOURCE="${OSS_SOURCE:-/root/apps/oss/data}"
LOG="/var/log/oss-restic-backup.log"
KEEP_DAYS=7
RUN_PRUNE="${OSS_RUN_PRUNE:-0}"

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "${LOG}"; }

log "=== OSS Observatory restic backup started ==="
log "Source: ${SOURCE}"
log "Repo: ${REPO}"

if [[ ! -d "${SOURCE}" ]]; then
  log "[ERROR] Source path not found: ${SOURCE}"
  exit 1
fi

if [[ ! -f "${SOURCE}/pb_data/data.db" ]]; then
  log "[WARN] Expected PocketBase database missing: ${SOURCE}/pb_data/data.db"
fi

# Preflight the remote repo before stopping the app. If Google Drive/rclone is
# rate-limited or unavailable, fail while OSS is still serving traffic.
if ! restic snapshots --repo "${REPO}" >/dev/null 2>&1; then
  log "[INFO] Restic repo unavailable or not initialized, attempting init: ${REPO}"
  restic init --repo "${REPO}" 2>&1 | tee -a "${LOG}"
fi

if ! restic snapshots --repo "${REPO}" >/dev/null 2>&1; then
  log "[ERROR] Restic repo unavailable after preflight/init; aborting before service stop"
  exit 1
fi

STAGING_ROOT="${OSS_STAGING_ROOT:-/var/tmp/oss-restic-source}"
STAGED_SOURCE="${STAGING_ROOT}/root/apps/oss/data"
cleanup_staging() { rm -rf "${STAGING_ROOT}"; }

SERVICE_WAS_ACTIVE=0
if systemctl is-active --quiet oss.service; then
  SERVICE_WAS_ACTIVE=1
  log "Stopping oss.service briefly to stage a consistent PocketBase/SQLite snapshot"
  systemctl stop oss.service
fi

restart_service_if_needed() {
  if [[ "${SERVICE_WAS_ACTIVE}" == "1" ]]; then
    log "Starting oss.service after local staging"
    systemctl start oss.service || log "[WARN] Could not restart oss.service"
  fi
}
trap 'restart_service_if_needed; cleanup_staging' EXIT

mkdir -p "$(dirname "${STAGED_SOURCE}")"
if command -v rsync >/dev/null 2>&1; then
  rsync -a --delete "${SOURCE}/" "${STAGED_SOURCE}/"
else
  mkdir -p "${STAGED_SOURCE}"
  cp -a "${SOURCE}/." "${STAGED_SOURCE}/"
fi

trap - EXIT
restart_service_if_needed
trap cleanup_staging EXIT

if restic backup "${STAGED_SOURCE}" \
  --repo "${REPO}" \
  --host poppy \
  --tag oss \
  --tag pocketbase \
  2>&1 | tee -a "${LOG}"; then
  log "[OK] Backup complete"
else
  log "[ERROR] Backup failed"
  exit 1
fi

if [[ "${RUN_PRUNE}" == "1" ]]; then
  if restic forget \
    --repo "${REPO}" \
    --group-by host,tags \
    --keep-daily "${KEEP_DAYS}" \
    --prune \
    2>&1 | tee -a "${LOG}"; then
    log "[OK] Prune complete"
  else
    log "[WARN] Prune failed"
  fi
else
  log "[INFO] Prune skipped by app script; central restic-prune.timer handles OSS retention"
fi

trap - EXIT
cleanup_staging
log "=== OSS Observatory restic backup done ==="
