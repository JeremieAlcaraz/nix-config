#!/usr/bin/env bash
set -euo pipefail

: "${APP_NAME:?APP_NAME is required}"
: "${RESTIC_REPO:?RESTIC_REPO is required}"
: "${RESTIC_SOURCE:?RESTIC_SOURCE is required}"

RESTIC_PASSWORD_FILE="${RESTIC_PASSWORD_FILE:-/root/.config/restic/password}"
RESTIC_HOST="${RESTIC_HOST:-$(hostname -s)}"
RESTIC_TAGS="${RESTIC_TAGS:-${APP_NAME}}"
KEEP_DAILY="${KEEP_DAILY:-7}"
LOG_FILE="${LOG_FILE:-/var/log/${APP_NAME}-restic-backup.log}"
EXCLUDES_FILE="${EXCLUDES_FILE:-}"

log() {
  echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "${LOG_FILE}"
}

if [[ ! -f "${RESTIC_PASSWORD_FILE}" ]]; then
  log "[ERROR] Missing restic password file: ${RESTIC_PASSWORD_FILE}"
  exit 1
fi

if [[ ! -d "${RESTIC_SOURCE}" ]]; then
  log "[ERROR] Source path not found: ${RESTIC_SOURCE}"
  exit 1
fi

backup_args=(
  backup "${RESTIC_SOURCE}"
  --repo "${RESTIC_REPO}"
  --host "${RESTIC_HOST}"
)

for tag in ${RESTIC_TAGS}; do
  backup_args+=(--tag "${tag}")
done

if [[ -n "${EXCLUDES_FILE}" && -f "${EXCLUDES_FILE}" ]]; then
  backup_args+=(--exclude-file "${EXCLUDES_FILE}")
fi

log "=== ${APP_NAME} restic backup started ==="
log "Source: ${RESTIC_SOURCE}"
log "Repo: ${RESTIC_REPO}"
log "Host: ${RESTIC_HOST}"
log "Tags: ${RESTIC_TAGS}"

if RESTIC_PASSWORD_FILE="${RESTIC_PASSWORD_FILE}" restic "${backup_args[@]}" 2>&1 | tee -a "${LOG_FILE}"; then
  log "[OK] Backup complete"
else
  log "[ERROR] Backup failed"
  exit 1
fi

if [[ "${RESTIC_FORGET:-1}" == "1" ]]; then
  if RESTIC_PASSWORD_FILE="${RESTIC_PASSWORD_FILE}" restic forget \
    --repo "${RESTIC_REPO}" \
    --host "${RESTIC_HOST}" \
    --keep-daily "${KEEP_DAILY}" \
    --prune \
    2>&1 | tee -a "${LOG_FILE}"; then
    log "[OK] Prune complete"
  else
    log "[WARN] Prune failed"
  fi
fi

log "=== ${APP_NAME} restic backup done ==="
