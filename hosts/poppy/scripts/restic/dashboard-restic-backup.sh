#!/usr/bin/env bash
# dashboard-restic-backup.sh — backup Dashboard appdata via restic
#
# Dashboard stores durable state in /root/apps/dashboard/appdata (SQLite DB,
# Redis persistence, uploads/imports). Compose, env and systemd files are
# declarative infra state and are restored by poppy-apply, not this repo.
set -euo pipefail

export RESTIC_PASSWORD
RESTIC_PASSWORD="$(grep '^RESTIC_PASSWORD=' /root/.config/restic/env | tr -d "'" | cut -d= -f2-)"

REPO="rclone:gdrive_capsule:dashboard"
SOURCE="${DASHBOARD_SOURCE:-/root/apps/dashboard/appdata}"
LOG="/var/log/dashboard-restic-backup.log"
KEEP_DAYS=7
RUN_PRUNE="${DASHBOARD_RUN_PRUNE:-0}"

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "${LOG}"; }

log "=== Dashboard restic backup started ==="
log "Source: ${SOURCE}"
log "Repo: ${REPO}"

if [[ ! -d "${SOURCE}" ]]; then
  log "[ERROR] Source path not found: ${SOURCE}"
  exit 1
fi

if [[ ! -f "${SOURCE}/db/db.sqlite" ]]; then
  log "[WARN] Expected Dashboard SQLite database missing: ${SOURCE}/db/db.sqlite"
fi

# Preflight the remote repo before stopping the app. If Google Drive/rclone is
# rate-limited or unavailable, fail while Dashboard is still serving traffic.
if ! restic snapshots --repo "${REPO}" >/dev/null 2>&1; then
  log "[INFO] Restic repo unavailable or not initialized, attempting init: ${REPO}"
  restic init --repo "${REPO}" 2>&1 | tee -a "${LOG}"
fi

if ! restic snapshots --repo "${REPO}" >/dev/null 2>&1; then
  log "[ERROR] Restic repo unavailable after preflight/init; aborting before service stop"
  exit 1
fi

STAGING_ROOT="${DASHBOARD_STAGING_ROOT:-/var/tmp/dashboard-restic-source}"
STAGED_SOURCE="${STAGING_ROOT}/root/apps/dashboard/appdata"
cleanup_staging() { rm -rf "${STAGING_ROOT}"; }

SERVICE_WAS_ACTIVE=0
if systemctl is-active --quiet dashboard.service; then
  SERVICE_WAS_ACTIVE=1
  log "Stopping dashboard.service briefly to stage a consistent SQLite/Redis snapshot"
  systemctl stop dashboard.service
fi

restart_service_if_needed() {
  if [[ "${SERVICE_WAS_ACTIVE}" == "1" ]]; then
    log "Starting dashboard.service after local staging"
    systemctl start dashboard.service || log "[WARN] Could not restart dashboard.service"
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
  --tag dashboard \
  --tag homarr \
  --tag appdata \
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
  log "[INFO] Prune skipped by app script; central restic-prune.timer handles Dashboard retention"
fi

trap - EXIT
cleanup_staging
log "=== Dashboard restic backup done ==="
