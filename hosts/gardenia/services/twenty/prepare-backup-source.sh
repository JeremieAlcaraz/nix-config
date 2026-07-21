#!/usr/bin/env bash
set -euo pipefail

APP_DIR="${APP_DIR:-/opt/daisy-apps/twenty}"
ENV_FILE="${ENV_FILE:-${APP_DIR}/.env}"
BACKUP_SOURCE="${BACKUP_SOURCE:-${APP_DIR}/backup-source}"
TMP_DIR="${BACKUP_SOURCE}.tmp"
DB_CONTAINER="${DB_CONTAINER:-twenty-db}"
SERVER_VOLUME="${SERVER_VOLUME:-twenty_twenty-server-data}"

log() {
  echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*"
}

if [[ ! -f "${ENV_FILE}" ]]; then
  log "[ERROR] Missing env file: ${ENV_FILE}" >&2
  exit 1
fi

# shellcheck disable=SC1090
set -a
source "${ENV_FILE}"
set +a

PG_DATABASE_USER="${PG_DATABASE_USER:-postgres}"
PG_DATABASE_NAME="${PG_DATABASE_NAME:-default}"
: "${PG_DATABASE_PASSWORD:?PG_DATABASE_PASSWORD is required in ${ENV_FILE}}"

if ! podman inspect "${DB_CONTAINER}" >/dev/null 2>&1; then
  log "[ERROR] Missing DB container: ${DB_CONTAINER}" >&2
  exit 1
fi

if [[ "$(podman inspect -f '{{.State.Running}}' "${DB_CONTAINER}")" != "true" ]]; then
  log "[ERROR] DB container is not running: ${DB_CONTAINER}" >&2
  exit 1
fi

SERVER_VOLUME_PATH="$(podman volume inspect "${SERVER_VOLUME}" --format '{{.Mountpoint}}')"
if [[ -z "${SERVER_VOLUME_PATH}" || ! -d "${SERVER_VOLUME_PATH}" ]]; then
  log "[ERROR] Missing server volume path for ${SERVER_VOLUME}" >&2
  exit 1
fi

rm -rf "${TMP_DIR}"
mkdir -p "${TMP_DIR}/db" "${TMP_DIR}/server-local-storage" "${TMP_DIR}/metadata"
chmod 0700 "${TMP_DIR}"

log "Creating PostgreSQL custom-format dump from ${DB_CONTAINER}/${PG_DATABASE_NAME}"
printf -v PGPASSWORD '%s' "${PG_DATABASE_PASSWORD}"
export PGPASSWORD
podman exec \
  -e PGPASSWORD \
  "${DB_CONTAINER}" \
  pg_dump \
    --format=custom \
    --no-owner \
    --no-privileges \
    --username "${PG_DATABASE_USER}" \
    --dbname "${PG_DATABASE_NAME}" \
  > "${TMP_DIR}/db/${PG_DATABASE_NAME}.dump"

log "Recording plain schema for quick inspection"
podman exec \
  -e PGPASSWORD \
  "${DB_CONTAINER}" \
  pg_dump \
    --schema-only \
    --no-owner \
    --no-privileges \
    --username "${PG_DATABASE_USER}" \
    --dbname "${PG_DATABASE_NAME}" \
  > "${TMP_DIR}/db/${PG_DATABASE_NAME}-schema.sql"

log "Copying Twenty server local-storage from ${SERVER_VOLUME_PATH}"
rsync -a --delete "${SERVER_VOLUME_PATH}/" "${TMP_DIR}/server-local-storage/"

cat > "${TMP_DIR}/metadata/backup-manifest.txt" <<EOF
app=twenty
created_at=$(date -u '+%Y-%m-%dT%H:%M:%SZ')
host=$(hostname -s)
db_container=${DB_CONTAINER}
db_name=${PG_DATABASE_NAME}
db_user=${PG_DATABASE_USER}
server_volume=${SERVER_VOLUME}
source=transaction-safe-pg-dump-plus-server-local-storage
EOF

chmod -R go-rwx "${TMP_DIR}"
rm -rf "${BACKUP_SOURCE}.previous"
if [[ -d "${BACKUP_SOURCE}" ]]; then
  mv "${BACKUP_SOURCE}" "${BACKUP_SOURCE}.previous"
fi
mv "${TMP_DIR}" "${BACKUP_SOURCE}"
rm -rf "${BACKUP_SOURCE}.previous"

log "Prepared backup source at ${BACKUP_SOURCE}"
find "${BACKUP_SOURCE}" -maxdepth 3 -type f | sort
