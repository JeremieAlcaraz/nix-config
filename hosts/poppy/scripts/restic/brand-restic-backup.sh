#!/usr/bin/env bash
# brand-restic-backup.sh — backup Brand app state via restic
#
# Brand stores visual asset objects in Garage bucket `brand`; those objects are
# covered by the global garage-restic-backup timer. This app backup captures
# Brand-specific runtime state: PocketBase data/migrations/hooks and .local.
# Restore full Brand by restoring Garage first, then this Brand repo.
set -euo pipefail

export RESTIC_PASSWORD
RESTIC_PASSWORD="$(grep '^RESTIC_PASSWORD=' /root/.config/restic/env | tr -d "'" | cut -d= -f2-)"

REPO="rclone:gdrive_capsule:brand"
SOURCE="${BRAND_SOURCE:-/root/apps/brand}"
LOG="/var/log/brand-restic-backup.log"
KEEP_DAYS=7
RUN_PRUNE="${BRAND_RUN_PRUNE:-0}"

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "${LOG}"; }

log "=== Brand restic backup started ==="
log "Source: ${SOURCE}"
log "Repo: ${REPO}"
log "Garage dependency: bucket brand is backed up by garage-restic-backup.timer"

SERVICE_WAS_ACTIVE=0
if systemctl is-active --quiet brand.service; then
  SERVICE_WAS_ACTIVE=1
  log "Stopping brand.service for a consistent PocketBase/SQLite snapshot"
  systemctl stop brand.service
fi

restart_service_if_needed() {
  if [[ "${SERVICE_WAS_ACTIVE}" == "1" ]]; then
    log "Starting brand.service after backup"
    systemctl start brand.service || log "[WARN] Could not restart brand.service"
  fi
}
trap restart_service_if_needed EXIT

if [[ ! -d "${SOURCE}" ]]; then
  log "[ERROR] Source path not found: ${SOURCE}"
  exit 1
fi

for required in "${SOURCE}/pocketbase" "${SOURCE}/.local"; do
  if [[ ! -d "${required}" ]]; then
    log "[WARN] Expected Brand state path missing: ${required}"
  fi
done

if ! restic snapshots --repo "${REPO}" >/dev/null 2>&1; then
  log "[INFO] Restic repo not found, initializing: ${REPO}"
  restic init --repo "${REPO}" 2>&1 | tee -a "${LOG}"
fi

if restic backup "${SOURCE}" \
  --repo "${REPO}" \
  --host poppy \
  --tag brand \
  --tag garage-dependent \
  --exclude="compose.yml" \
  --exclude=".env" \
  --exclude="*.log" \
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
  log "[INFO] Prune skipped by app script; central restic-prune.timer handles Brand retention"
fi

trap - EXIT
restart_service_if_needed
log "=== Brand restic backup done ==="
