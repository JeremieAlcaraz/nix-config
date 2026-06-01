#!/usr/bin/env bash
set -euo pipefail

DRY_RUN=0
if [[ "${1:-}" == "--dry-run" ]]; then
  DRY_RUN=1
fi

STAGE_DIR="${STAGE_DIR:-/var/lib/poppy-deploy}"

# Stage files
RCLONE_CONF_STAGE="${STAGE_DIR}/rclone.conf"
SYNC_SCRIPT_STAGE="${STAGE_DIR}/sync-capsule.sh"
CRON_LINE_STAGE="${STAGE_DIR}/cron-line.txt"

MEMOS_BACKUP_STAGE="${STAGE_DIR}/memos-backup.sh"
MEMOS_UPLOAD_STAGE="${STAGE_DIR}/memos-upload-backups.sh"
VIKUNJA_BACKUP_STAGE="${STAGE_DIR}/vikunja-backup.sh"
VIKUNJA_UPLOAD_STAGE="${STAGE_DIR}/vikunja-upload-backups.sh"
MOODBOARD_BACKUP_STAGE="${STAGE_DIR}/moodboard-backup.sh"

MEMOS_BACKUP_SERVICE_STAGE="${STAGE_DIR}/memos-backup.service"
MEMOS_BACKUP_TIMER_STAGE="${STAGE_DIR}/memos-backup.timer"

MEMOS_COMPOSE_STAGE="${STAGE_DIR}/memos-compose.yml"
VIKUNJA_COMPOSE_STAGE="${STAGE_DIR}/vikunja-compose.yml"
MOODBOARD_COMPOSE_STAGE="${STAGE_DIR}/moodboard-compose.yml"
INSPIRATION_COMPOSE_STAGE="${STAGE_DIR}/inspiration-compose.yml"
VIKUNJA_ENV_STAGE="${STAGE_DIR}/vikunja.env"
MOODBOARD_ENV_STAGE="${STAGE_DIR}/moodboard.env"
INSPIRATION_ENV_STAGE="${STAGE_DIR}/inspiration.env"

MEMOS_SERVICE_STAGE="${STAGE_DIR}/memos.service"
VIKUNJA_SERVICE_STAGE="${STAGE_DIR}/vikunja.service"
MOODBOARD_SERVICE_STAGE="${STAGE_DIR}/moodboard.service"
INSPIRATION_SERVICE_STAGE="${STAGE_DIR}/inspiration.service"

GARAGE_COMPOSE_STAGE="${STAGE_DIR}/garage-compose.yml"
GARAGE_CONFIG_STAGE="${STAGE_DIR}/garage-prod.toml"
GARAGE_SERVICE_STAGE="${STAGE_DIR}/garage.service"
GARAGE_BOOTSTRAP_STAGE="${STAGE_DIR}/garage-bootstrap.sh"
MIMIFIT_RESOLVER_COMPOSE_STAGE="${STAGE_DIR}/mimifit-signed-url-resolver-compose.yml"
MIMIFIT_RESOLVER_CONTAINERFILE_STAGE="${STAGE_DIR}/mimifit-signed-url-resolver-Containerfile"
MIMIFIT_RESOLVER_PACKAGE_JSON_STAGE="${STAGE_DIR}/mimifit-signed-url-resolver-package.json"
MIMIFIT_RESOLVER_SRC_STAGE="${STAGE_DIR}/mimifit-signed-url-resolver-index.ts"
MIMIFIT_RESOLVER_ENV_STAGE="${STAGE_DIR}/mimifit-signed-url-resolver.env"
MIMIFIT_RESOLVER_SERVICE_STAGE="${STAGE_DIR}/mimifit-signed-url-resolver.service"
PROMPT_LIB_IMG_COMPOSE_STAGE="${STAGE_DIR}/prompt-lib-img-compose.yml"
PROMPT_LIB_IMG_ENV_STAGE="${STAGE_DIR}/prompt-lib-img.env"
PROMPT_LIB_IMG_SERVICE_STAGE="${STAGE_DIR}/prompt-lib-img.service"
IMAGIA_COMPOSE_STAGE="${STAGE_DIR}/imagia-compose.yml"
IMAGIA_ENV_STAGE="${STAGE_DIR}/imagia.env"
IMAGIA_SERVICE_STAGE="${STAGE_DIR}/imagia.service"
MEMOS_S3_BACKUP_STAGE="${STAGE_DIR}/memos-backup-s3.sh"
MEMOS_ENV_S3_STAGE="${STAGE_DIR}/memos.env.s3"
MEMOS_STORAGE_INIT_STAGE="${STAGE_DIR}/memos-storage-init.sh"
MEMOS_STORAGE_MIGRATE_STAGE="${STAGE_DIR}/memos-storage-migrate.sh"
MEMOS_S3_BACKUP_SVC_STAGE="${STAGE_DIR}/memos-s3-backup.service"
MEMOS_S3_BACKUP_TMR_STAGE="${STAGE_DIR}/memos-s3-backup.timer"

# Twenty
TWENTY_COMPOSE_STAGE="${STAGE_DIR}/twenty-compose.yml"
TWENTY_ENV_STAGE="${STAGE_DIR}/twenty.env"
TWENTY_SVC_STAGE="${STAGE_DIR}/twenty.service"

# Twenty backup
TWENTY_BACKUP_STAGE="${STAGE_DIR}/twenty-backup.sh"
TWENTY_BACKUP_SVC_STAGE="${STAGE_DIR}/twenty-backup.service"
TWENTY_BACKUP_TMR_STAGE="${STAGE_DIR}/twenty-backup.timer"

# Restic
RESTIC_ENV_STAGE="${STAGE_DIR}/restic.env"
RESTIC_INIT_STAGE="${STAGE_DIR}/restic-init.sh"
RESTIC_PRUNE_STAGE="${STAGE_DIR}/restic-prune.sh"
RESTIC_PRUNE_SVC_STAGE="${STAGE_DIR}/restic-prune.service"
RESTIC_PRUNE_TMR_STAGE="${STAGE_DIR}/restic-prune.timer"
RESTIC_RESTORE_STAGE="${STAGE_DIR}/restic-restore.sh"
RESTIC_RESTORE_STACK_STAGE="${STAGE_DIR}/restic-restore-stack.sh"
RESTIC_MEMOS_BACKUP_STAGE="${STAGE_DIR}/memos-restic-backup.sh"
RESTIC_VIKUNJA_BACKUP_STAGE="${STAGE_DIR}/vikunja-restic-backup.sh"
RESTIC_MOODBOARD_BACKUP_STAGE="${STAGE_DIR}/moodboard-restic-backup.sh"
RESTIC_INSPIRATION_BACKUP_STAGE="${STAGE_DIR}/inspiration-restic-backup.sh"
RESTIC_TWENTY_BACKUP_STAGE="${STAGE_DIR}/twenty-restic-backup.sh"
RESTIC_GARAGE_BACKUP_STAGE="${STAGE_DIR}/garage-restic-backup.sh"
RESTIC_PROMPT_LIB_IMG_BACKUP_STAGE="${STAGE_DIR}/prompt-lib-img-restic-backup.sh"
RESTIC_IMAGIA_BACKUP_STAGE="${STAGE_DIR}/imagia-restic-backup.sh"
RESTIC_SMOKE_ALL_STAGE="${STAGE_DIR}/restic-smoke-restore-all.sh"
RESTIC_SNAPSHOTS_METRICS_STAGE="${STAGE_DIR}/restic-snapshots-metrics.sh"
RESTIC_SNAPSHOTS_METRICS_SVC_STAGE="${STAGE_DIR}/restic-snapshots-metrics.service"
RESTIC_SNAPSHOTS_METRICS_TMR_STAGE="${STAGE_DIR}/restic-snapshots-metrics.timer"
NODE_EXPORTER_DEFAULT_STAGE="${STAGE_DIR}/prometheus-node-exporter.default"
MEMOS_RESTIC_BACKUP_SVC_STAGE="${STAGE_DIR}/memos-restic-backup.service"
MEMOS_RESTIC_BACKUP_TMR_STAGE="${STAGE_DIR}/memos-restic-backup.timer"
VIKUNJA_RESTIC_BACKUP_SVC_STAGE="${STAGE_DIR}/vikunja-restic-backup.service"
VIKUNJA_RESTIC_BACKUP_TMR_STAGE="${STAGE_DIR}/vikunja-restic-backup.timer"
MOODBOARD_RESTIC_BACKUP_SVC_STAGE="${STAGE_DIR}/moodboard-restic-backup.service"
MOODBOARD_RESTIC_BACKUP_TMR_STAGE="${STAGE_DIR}/moodboard-restic-backup.timer"
INSPIRATION_RESTIC_BACKUP_SVC_STAGE="${STAGE_DIR}/inspiration-restic-backup.service"
INSPIRATION_RESTIC_BACKUP_TMR_STAGE="${STAGE_DIR}/inspiration-restic-backup.timer"
TWENTY_RESTIC_BACKUP_SVC_STAGE="${STAGE_DIR}/twenty-restic-backup.service"
TWENTY_RESTIC_BACKUP_TMR_STAGE="${STAGE_DIR}/twenty-restic-backup.timer"
GARAGE_RESTIC_BACKUP_SVC_STAGE="${STAGE_DIR}/garage-restic-backup.service"
GARAGE_RESTIC_BACKUP_TMR_STAGE="${STAGE_DIR}/garage-restic-backup.timer"
PROMPT_LIB_IMG_RESTIC_BACKUP_SVC_STAGE="${STAGE_DIR}/prompt-lib-img-restic-backup.service"
PROMPT_LIB_IMG_RESTIC_BACKUP_TMR_STAGE="${STAGE_DIR}/prompt-lib-img-restic-backup.timer"
IMAGIA_RESTIC_BACKUP_SVC_STAGE="${STAGE_DIR}/imagia-restic-backup.service"
IMAGIA_RESTIC_BACKUP_TMR_STAGE="${STAGE_DIR}/imagia-restic-backup.timer"

# Legacy Garage config path (for migration)
LEGACY_GARAGE_DATA_VOLUME="moodboard_garage-data"
LEGACY_GARAGE_CONFIG="/root/apps/moodboard/infra/garage/garage-prod.toml"

# Targets
TARGET_RCLONE_CONF="/root/.config/rclone/rclone.conf"
TARGET_SYNC_SCRIPT="/root/sync-capsule.sh"

TARGET_MEMOS_BACKUP="/root/apps/memos/scripts/backup.sh"
TARGET_MEMOS_UPLOAD="/root/apps/memos/scripts/upload-backups.sh"
TARGET_MEMOS_S3_BACKUP="/root/apps/memos/scripts/backup-s3.sh"
TARGET_MEMOS_ENV_S3="/root/apps/memos/.env.s3"
TARGET_MEMOS_STORAGE_MIGRATE="/root/apps/memos/scripts/migrate-to-s3.sh"
TARGET_VIKUNJA_BACKUP="/root/apps/vikunja/scripts/backup.sh"
TARGET_VIKUNJA_UPLOAD="/root/apps/vikunja/scripts/upload-backups.sh"
TARGET_MOODBOARD_BACKUP_A="/root/apps/moodboard/backup-moodboard.sh"
TARGET_MOODBOARD_BACKUP_B="/root/apps/moodboard/scripts/backup-moodboard.sh"

TARGET_MEMOS_BACKUP_SERVICE="/etc/systemd/system/memos-backup.service"
TARGET_MEMOS_BACKUP_TIMER="/etc/systemd/system/memos-backup.timer"
TARGET_MEMOS_S3_BACKUP_SERVICE="/etc/systemd/system/memos-s3-backup.service"
TARGET_MEMOS_S3_BACKUP_TIMER="/etc/systemd/system/memos-s3-backup.timer"

TARGET_MEMOS_COMPOSE="/root/apps/memos/compose.yml"
TARGET_VIKUNJA_COMPOSE="/root/apps/vikunja/compose.yml"
TARGET_MOODBOARD_COMPOSE="/root/apps/moodboard/compose.yml"
TARGET_INSPIRATION_DIR="/root/apps/inspiration"
TARGET_INSPIRATION_COMPOSE="/root/apps/inspiration/compose.yml"
TARGET_INSPIRATION_ENV="/root/apps/inspiration/.env"
TARGET_INSPIRATION_ENV_PROD="/root/apps/inspiration/.env.prod"
TARGET_VIKUNJA_ENV="/root/apps/vikunja/.env"
TARGET_MOODBOARD_ENV="/root/apps/moodboard/.env"
TARGET_MOODBOARD_ENV_PROD="/root/apps/moodboard/.env.prod"

TARGET_TWENTY_COMPOSE="/root/apps/twenty/compose.yml"
TARGET_TWENTY_ENV="/root/apps/twenty/.env"
TARGET_TWENTY_SVC="/etc/systemd/system/twenty.service"

TARGET_TWENTY_BACKUP="/root/apps/twenty/scripts/backup.sh"
TARGET_TWENTY_BACKUP_SVC="/etc/systemd/system/twenty-backup.service"
TARGET_TWENTY_BACKUP_TMR="/etc/systemd/system/twenty-backup.timer"

TARGET_RESTIC_ENV="/root/.config/restic/env"
TARGET_RESTIC_DIR="/root/apps/restic"
TARGET_RESTIC_PRUNE="/root/apps/restic/restic-prune.sh"
TARGET_RESTIC_PRUNE_SERVICE="/etc/systemd/system/restic-prune.service"
TARGET_RESTIC_PRUNE_TIMER="/etc/systemd/system/restic-prune.timer"
TARGET_RESTIC_RESTORE="/root/apps/restic/restic-restore.sh"
TARGET_RESTIC_RESTORE_STACK="/root/apps/restic/restic-restore-stack.sh"
TARGET_RESTIC_MEMOS_BACKUP="/root/apps/restic/memos-restic-backup.sh"
TARGET_RESTIC_VIKUNJA_BACKUP="/root/apps/restic/vikunja-restic-backup.sh"
TARGET_RESTIC_MOODBOARD_BACKUP="/root/apps/restic/moodboard-restic-backup.sh"
TARGET_RESTIC_INSPIRATION_BACKUP="/root/apps/restic/inspiration-restic-backup.sh"
TARGET_RESTIC_TWENTY_BACKUP="/root/apps/restic/twenty-restic-backup.sh"
TARGET_RESTIC_GARAGE_BACKUP="/root/apps/restic/garage-restic-backup.sh"
TARGET_RESTIC_PROMPT_LIB_IMG_BACKUP="/root/apps/restic/prompt-lib-img-restic-backup.sh"
TARGET_RESTIC_IMAGIA_BACKUP="/root/apps/restic/imagia-restic-backup.sh"
TARGET_RESTIC_SMOKE_ALL="/root/apps/restic/restic-smoke-restore-all.sh"
TARGET_RESTIC_SNAPSHOTS_METRICS="/root/apps/restic/restic-snapshots-metrics.sh"
TARGET_RESTIC_SNAPSHOTS_METRICS_SVC="/etc/systemd/system/restic-snapshots-metrics.service"
TARGET_RESTIC_SNAPSHOTS_METRICS_TMR="/etc/systemd/system/restic-snapshots-metrics.timer"
TARGET_NODE_EXPORTER_DEFAULT="/etc/default/prometheus-node-exporter"
TARGET_NODE_EXPORTER_TEXTFILE_DIR="/var/lib/prometheus/node-exporter"
TARGET_MEMOS_RESTIC_BACKUP_SVC="/etc/systemd/system/memos-restic-backup.service"
TARGET_MEMOS_RESTIC_BACKUP_TMR="/etc/systemd/system/memos-restic-backup.timer"
TARGET_VIKUNJA_RESTIC_BACKUP_SVC="/etc/systemd/system/vikunja-restic-backup.service"
TARGET_VIKUNJA_RESTIC_BACKUP_TMR="/etc/systemd/system/vikunja-restic-backup.timer"
TARGET_MOODBOARD_RESTIC_BACKUP_SVC="/etc/systemd/system/moodboard-restic-backup.service"
TARGET_MOODBOARD_RESTIC_BACKUP_TMR="/etc/systemd/system/moodboard-restic-backup.timer"
TARGET_INSPIRATION_RESTIC_BACKUP_SVC="/etc/systemd/system/inspiration-restic-backup.service"
TARGET_INSPIRATION_RESTIC_BACKUP_TMR="/etc/systemd/system/inspiration-restic-backup.timer"
TARGET_TWENTY_RESTIC_BACKUP_SVC="/etc/systemd/system/twenty-restic-backup.service"
TARGET_TWENTY_RESTIC_BACKUP_TMR="/etc/systemd/system/twenty-restic-backup.timer"
TARGET_GARAGE_RESTIC_BACKUP_SVC="/etc/systemd/system/garage-restic-backup.service"
TARGET_GARAGE_RESTIC_BACKUP_TMR="/etc/systemd/system/garage-restic-backup.timer"
TARGET_PROMPT_LIB_IMG_RESTIC_BACKUP_SVC="/etc/systemd/system/prompt-lib-img-restic-backup.service"
TARGET_PROMPT_LIB_IMG_RESTIC_BACKUP_TMR="/etc/systemd/system/prompt-lib-img-restic-backup.timer"
TARGET_IMAGIA_RESTIC_BACKUP_SVC="/etc/systemd/system/imagia-restic-backup.service"
TARGET_IMAGIA_RESTIC_BACKUP_TMR="/etc/systemd/system/imagia-restic-backup.timer"

TARGET_MEMOS_SVC="/etc/systemd/system/memos.service"
TARGET_VIKUNJA_SVC="/etc/systemd/system/vikunja.service"
TARGET_MOODBOARD_SVC="/etc/systemd/system/moodboard.service"
TARGET_INSPIRATION_SVC="/etc/systemd/system/inspiration.service"

TARGET_GARAGE_DIR="/root/apps/garage"
TARGET_GARAGE_COMPOSE="/root/apps/garage/compose.yml"
TARGET_GARAGE_CONFIG="/root/apps/garage/garage-prod.toml"
TARGET_GARAGE_DATA="/root/apps/garage/data"
TARGET_GARAGE_SVC="/etc/systemd/system/garage.service"
TARGET_GARAGE_BOOTSTRAP="/root/apps/garage/garage-bootstrap.sh"
TARGET_MEMOS_STORAGE_INIT="/root/apps/garage/memos-storage-init.sh"

TARGET_MIMIFIT_RESOLVER_DIR="/root/apps/mimifit-signed-url-resolver"
TARGET_MIMIFIT_RESOLVER_COMPOSE="/root/apps/mimifit-signed-url-resolver/compose.yml"
TARGET_MIMIFIT_RESOLVER_CONTAINERFILE="/root/apps/mimifit-signed-url-resolver/Containerfile"
TARGET_MIMIFIT_RESOLVER_PACKAGE_JSON="/root/apps/mimifit-signed-url-resolver/package.json"
TARGET_MIMIFIT_RESOLVER_SRC="/root/apps/mimifit-signed-url-resolver/src/index.ts"
TARGET_MIMIFIT_RESOLVER_ENV="/root/apps/mimifit-signed-url-resolver/.env"
TARGET_MIMIFIT_RESOLVER_SVC="/etc/systemd/system/mimifit-signed-url-resolver.service"
LEGACY_PRE_MIMIFIT_RESOLVER_DIR="/root/apps/librefit-signed-url-resolver"
LEGACY_PRE_MIMIFIT_RESOLVER_SVC="/etc/systemd/system/librefit-signed-url-resolver.service"

TARGET_PROMPT_LIB_IMG_DIR="/root/apps/prompt-lib-img"
TARGET_PROMPT_LIB_IMG_COMPOSE="/root/apps/prompt-lib-img/compose.yml"
TARGET_PROMPT_LIB_IMG_ENV="/root/apps/prompt-lib-img/.env"
TARGET_PROMPT_LIB_IMG_SVC="/etc/systemd/system/prompt-lib-img.service"
TARGET_IMAGIA_DIR="/root/apps/imagia"
TARGET_IMAGIA_COMPOSE="/root/apps/imagia/compose.yml"
TARGET_IMAGIA_ENV="/root/apps/imagia/.env"
TARGET_IMAGIA_SVC="/etc/systemd/system/imagia.service"

BAK_DIR="/root/.bak"

NODE_EXPORTER_PKG="prometheus-node-exporter"
NODE_EXPORTER_SERVICE="prometheus-node-exporter"
SQLITE_PKG="sqlite3"

run() {
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    echo "[DRY-RUN] $*"
    return 0
  fi
  "$@"
}

require_file() {
  local f="$1"
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    return 0
  fi
  [[ -f "${f}" ]] || { echo "[ERROR] missing file: ${f}"; exit 1; }
}

require_dir() {
  local d="$1"
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    return 0
  fi
  [[ -d "${d}" ]] || { echo "[ERROR] missing directory: ${d}"; exit 1; }
}

unlock_file() {
  local f="$1"
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    return 0
  fi
  chattr -i "${f}" 2>/dev/null || true
  chmod u+w "${f}" 2>/dev/null || true
}

lock_file() {
  local f="$1"
  local mode="$2"
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    echo "[DRY-RUN] chmod ${mode} ${f} && chattr +i ${f}"
    return 0
  fi
  chmod "${mode}" "${f}" 2>/dev/null || true
  chattr +i "${f}" 2>/dev/null || true
}

backup_if_exists() {
  local f="$1"
  if [[ -f "${f}" ]]; then
    local key
    key="$(echo "${f}" | sed 's#^/##; s#/#__#g')"
    run cp "${f}" "${BAK_DIR}/${key}.bak-${TS}"
  fi
}

ensure_pkg_installed() {
  local pkg="$1"
  if dpkg -s "${pkg}" >/dev/null 2>&1; then
    echo "[INFO] package already installed: ${pkg}"
    return 0
  fi
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    echo "[DRY-RUN] would run: apt-get update -qq && apt-get install -y ${pkg}"
    return 0
  fi
  apt-get update -qq
  DEBIAN_FRONTEND=noninteractive apt-get install -y "${pkg}"
}

cleanup_legacy_pre_mimifit_resolver() {
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    echo "[DRY-RUN] would disable --now librefit-signed-url-resolver.service"
    echo "[DRY-RUN] would remove ${LEGACY_PRE_MIMIFIT_RESOLVER_DIR} and ${LEGACY_PRE_MIMIFIT_RESOLVER_SVC}"
    return 0
  fi

  systemctl disable --now librefit-signed-url-resolver.service >/dev/null 2>&1 || true
  unlock_file "${LEGACY_PRE_MIMIFIT_RESOLVER_SVC}"
  if [[ -d "${LEGACY_PRE_MIMIFIT_RESOLVER_DIR}" ]]; then
    find "${LEGACY_PRE_MIMIFIT_RESOLVER_DIR}" -type f -exec chattr -i {} + 2>/dev/null || true
    find "${LEGACY_PRE_MIMIFIT_RESOLVER_DIR}" -type f -exec chmod u+w {} + 2>/dev/null || true
  fi
  rm -rf "${LEGACY_PRE_MIMIFIT_RESOLVER_DIR}" "${LEGACY_PRE_MIMIFIT_RESOLVER_SVC}"
}

cleanup_unused_zfs_units() {
  local units=(
    zfs-import-cache.service
    zfs-mount.service
    zfs-share.service
    zfs-volume-wait.service
    zfs-zed.service
    zfs-import.target
    zfs-volumes.target
    zfs.target
  )

  if [[ "${DRY_RUN}" -eq 1 ]]; then
    echo "[DRY-RUN] would check for ZFS pools and disable unused ZFS units if none exist"
    echo "[DRY-RUN] would run when no pools: systemctl disable --now ${units[*]}"
    echo "[DRY-RUN] would run when no pools: systemctl mask zfs-import-cache.service"
    echo "[DRY-RUN] would run when no pools: systemctl reset-failed systemd-udev-settle.service zfs-import-cache.service"
    return 0
  fi

  if command -v zpool >/dev/null 2>&1 && zpool list -H -o name 2>/dev/null | grep -q .; then
    echo "[INFO] ZFS pools detected; leaving ZFS units enabled"
    return 0
  fi

  echo "[INFO] No ZFS pool detected; disabling unused ZFS units"
  systemctl disable --now "${units[@]}" >/dev/null 2>&1 || true
  systemctl mask zfs-import-cache.service >/dev/null 2>&1 || true
  systemctl reset-failed systemd-udev-settle.service zfs-import-cache.service >/dev/null 2>&1 || true
}

# Validate stage files
for f in \
  "${RCLONE_CONF_STAGE}" "${SYNC_SCRIPT_STAGE}" "${CRON_LINE_STAGE}" \
  "${MEMOS_BACKUP_STAGE}" "${MEMOS_UPLOAD_STAGE}" "${VIKUNJA_BACKUP_STAGE}" "${VIKUNJA_UPLOAD_STAGE}" "${MOODBOARD_BACKUP_STAGE}" \
  "${MEMOS_BACKUP_SERVICE_STAGE}" "${MEMOS_BACKUP_TIMER_STAGE}" \
  "${MEMOS_COMPOSE_STAGE}" "${VIKUNJA_COMPOSE_STAGE}" "${MOODBOARD_COMPOSE_STAGE}" "${INSPIRATION_COMPOSE_STAGE}" \
  "${VIKUNJA_ENV_STAGE}" "${MOODBOARD_ENV_STAGE}" "${INSPIRATION_ENV_STAGE}" \
  "${MEMOS_SERVICE_STAGE}" "${VIKUNJA_SERVICE_STAGE}" "${MOODBOARD_SERVICE_STAGE}" "${INSPIRATION_SERVICE_STAGE}" \
  "${GARAGE_COMPOSE_STAGE}" "${GARAGE_CONFIG_STAGE}" "${GARAGE_SERVICE_STAGE}" "${GARAGE_BOOTSTRAP_STAGE}" \
  "${MIMIFIT_RESOLVER_COMPOSE_STAGE}" "${MIMIFIT_RESOLVER_CONTAINERFILE_STAGE}" "${MIMIFIT_RESOLVER_PACKAGE_JSON_STAGE}" "${MIMIFIT_RESOLVER_SRC_STAGE}" "${MIMIFIT_RESOLVER_ENV_STAGE}" "${MIMIFIT_RESOLVER_SERVICE_STAGE}" \
  "${PROMPT_LIB_IMG_COMPOSE_STAGE}" "${PROMPT_LIB_IMG_ENV_STAGE}" "${PROMPT_LIB_IMG_SERVICE_STAGE}" "${IMAGIA_COMPOSE_STAGE}" "${IMAGIA_ENV_STAGE}" "${IMAGIA_SERVICE_STAGE}" \
  "${MEMOS_S3_BACKUP_STAGE}" "${MEMOS_ENV_S3_STAGE}" "${MEMOS_STORAGE_INIT_STAGE}" "${MEMOS_STORAGE_MIGRATE_STAGE}" \
  "${MEMOS_S3_BACKUP_SVC_STAGE}" "${MEMOS_S3_BACKUP_TMR_STAGE}" \
  "${TWENTY_COMPOSE_STAGE}" "${TWENTY_ENV_STAGE}" "${TWENTY_SVC_STAGE}" \
  "${TWENTY_BACKUP_STAGE}" "${TWENTY_BACKUP_SVC_STAGE}" "${TWENTY_BACKUP_TMR_STAGE}" \
  "${RESTIC_ENV_STAGE}" "${RESTIC_INIT_STAGE}" \
  "${RESTIC_PRUNE_STAGE}" "${RESTIC_PRUNE_SVC_STAGE}" "${RESTIC_PRUNE_TMR_STAGE}" \
  "${RESTIC_RESTORE_STAGE}" "${RESTIC_RESTORE_STACK_STAGE}" "${RESTIC_MEMOS_BACKUP_STAGE}" "${RESTIC_VIKUNJA_BACKUP_STAGE}" "${RESTIC_MOODBOARD_BACKUP_STAGE}" "${RESTIC_INSPIRATION_BACKUP_STAGE}" "${RESTIC_TWENTY_BACKUP_STAGE}" "${RESTIC_GARAGE_BACKUP_STAGE}" "${RESTIC_PROMPT_LIB_IMG_BACKUP_STAGE}" "${RESTIC_IMAGIA_BACKUP_STAGE}" "${RESTIC_SMOKE_ALL_STAGE}" "${RESTIC_SNAPSHOTS_METRICS_STAGE}" "${RESTIC_SNAPSHOTS_METRICS_SVC_STAGE}" "${RESTIC_SNAPSHOTS_METRICS_TMR_STAGE}" "${NODE_EXPORTER_DEFAULT_STAGE}" \
  "${MEMOS_RESTIC_BACKUP_SVC_STAGE}" "${MEMOS_RESTIC_BACKUP_TMR_STAGE}" "${VIKUNJA_RESTIC_BACKUP_SVC_STAGE}" "${VIKUNJA_RESTIC_BACKUP_TMR_STAGE}" \
  "${MOODBOARD_RESTIC_BACKUP_SVC_STAGE}" "${MOODBOARD_RESTIC_BACKUP_TMR_STAGE}" "${INSPIRATION_RESTIC_BACKUP_SVC_STAGE}" "${INSPIRATION_RESTIC_BACKUP_TMR_STAGE}" "${TWENTY_RESTIC_BACKUP_SVC_STAGE}" "${TWENTY_RESTIC_BACKUP_TMR_STAGE}" "${GARAGE_RESTIC_BACKUP_SVC_STAGE}" "${GARAGE_RESTIC_BACKUP_TMR_STAGE}" "${PROMPT_LIB_IMG_RESTIC_BACKUP_SVC_STAGE}" "${PROMPT_LIB_IMG_RESTIC_BACKUP_TMR_STAGE}" "${IMAGIA_RESTIC_BACKUP_SVC_STAGE}" "${IMAGIA_RESTIC_BACKUP_TMR_STAGE}" ; do
  require_file "${f}"
done

# Ensure dirs
run mkdir -p /root/.config/rclone
run chmod 700 /root/.config/rclone
run mkdir -p "${BAK_DIR}" /root/apps/memos/scripts /root/apps/vikunja/scripts /root/apps/moodboard/scripts "${TARGET_INSPIRATION_DIR}" "${TARGET_INSPIRATION_DIR}/assets" "${TARGET_INSPIRATION_DIR}/.local" /root/apps/garage/data /root/apps/twenty /root/apps/twenty/scripts /root/apps/restic "${TARGET_NODE_EXPORTER_TEXTFILE_DIR}" "${TARGET_MIMIFIT_RESOLVER_DIR}/src" "${TARGET_PROMPT_LIB_IMG_DIR}" "${TARGET_PROMPT_LIB_IMG_DIR}/.local" "${TARGET_IMAGIA_DIR}" "${TARGET_IMAGIA_DIR}/.local"

# Ensure packages/services
ensure_pkg_installed "${NODE_EXPORTER_PKG}"
ensure_pkg_installed "${SQLITE_PKG}"
ensure_pkg_installed "gum"
if [[ "${DRY_RUN}" -eq 1 ]]; then
  echo "[DRY-RUN] would run: systemctl enable --now ${NODE_EXPORTER_SERVICE}"
else
  systemctl enable --now "${NODE_EXPORTER_SERVICE}" >/dev/null
fi

TS="$(date +%Y%m%d-%H%M%S)"

# unlock managed immutable files before replacing
for f in \
  "${TARGET_MEMOS_COMPOSE}" "${TARGET_VIKUNJA_COMPOSE}" "${TARGET_MOODBOARD_COMPOSE}" "${TARGET_INSPIRATION_COMPOSE}" \
  "${TARGET_VIKUNJA_ENV}" "${TARGET_MOODBOARD_ENV}" "${TARGET_MOODBOARD_ENV_PROD}" "${TARGET_INSPIRATION_ENV}" "${TARGET_INSPIRATION_ENV_PROD}" "${TARGET_MEMOS_ENV_S3}" \
  "${TARGET_TWENTY_COMPOSE}" "${TARGET_TWENTY_ENV}" "${TARGET_TWENTY_BACKUP}" \
  "${TARGET_MEMOS_SVC}" "${TARGET_VIKUNJA_SVC}" "${TARGET_MOODBOARD_SVC}" "${TARGET_INSPIRATION_SVC}" "${TARGET_TWENTY_SVC}" \
  "${TARGET_TWENTY_BACKUP_SVC}" "${TARGET_TWENTY_BACKUP_TMR}" "${TARGET_RESTIC_ENV}" \
  "${TARGET_RESTIC_PRUNE}" "${TARGET_RESTIC_PRUNE_SERVICE}" "${TARGET_RESTIC_PRUNE_TIMER}" "${TARGET_RESTIC_RESTORE}" "${TARGET_RESTIC_RESTORE_STACK}" \
  "${TARGET_RESTIC_MEMOS_BACKUP}" "${TARGET_RESTIC_VIKUNJA_BACKUP}" "${TARGET_RESTIC_MOODBOARD_BACKUP}" "${TARGET_RESTIC_INSPIRATION_BACKUP}" "${TARGET_RESTIC_TWENTY_BACKUP}" "${TARGET_RESTIC_GARAGE_BACKUP}" "${TARGET_RESTIC_PROMPT_LIB_IMG_BACKUP}" "${TARGET_RESTIC_IMAGIA_BACKUP}" "${TARGET_RESTIC_SMOKE_ALL}" "${TARGET_RESTIC_SNAPSHOTS_METRICS}" "${TARGET_RESTIC_SNAPSHOTS_METRICS_SVC}" "${TARGET_RESTIC_SNAPSHOTS_METRICS_TMR}" "${TARGET_NODE_EXPORTER_DEFAULT}" \
  "${TARGET_MEMOS_RESTIC_BACKUP_SVC}" "${TARGET_MEMOS_RESTIC_BACKUP_TMR}" "${TARGET_VIKUNJA_RESTIC_BACKUP_SVC}" "${TARGET_VIKUNJA_RESTIC_BACKUP_TMR}" \
  "${TARGET_MOODBOARD_RESTIC_BACKUP_SVC}" "${TARGET_MOODBOARD_RESTIC_BACKUP_TMR}" "${TARGET_INSPIRATION_RESTIC_BACKUP_SVC}" "${TARGET_INSPIRATION_RESTIC_BACKUP_TMR}" "${TARGET_TWENTY_RESTIC_BACKUP_SVC}" "${TARGET_TWENTY_RESTIC_BACKUP_TMR}" \
  "${TARGET_GARAGE_RESTIC_BACKUP_SVC}" "${TARGET_GARAGE_RESTIC_BACKUP_TMR}" "${TARGET_PROMPT_LIB_IMG_RESTIC_BACKUP_SVC}" "${TARGET_PROMPT_LIB_IMG_RESTIC_BACKUP_TMR}" "${TARGET_IMAGIA_RESTIC_BACKUP_SVC}" "${TARGET_IMAGIA_RESTIC_BACKUP_TMR}" \
  "${TARGET_GARAGE_COMPOSE}" "${TARGET_GARAGE_CONFIG}" "${TARGET_GARAGE_SVC}" \
  "${TARGET_MIMIFIT_RESOLVER_COMPOSE}" "${TARGET_MIMIFIT_RESOLVER_CONTAINERFILE}" "${TARGET_MIMIFIT_RESOLVER_PACKAGE_JSON}" "${TARGET_MIMIFIT_RESOLVER_SRC}" "${TARGET_MIMIFIT_RESOLVER_ENV}" "${TARGET_MIMIFIT_RESOLVER_SVC}" \
  "${TARGET_PROMPT_LIB_IMG_COMPOSE}" "${TARGET_PROMPT_LIB_IMG_ENV}" "${TARGET_PROMPT_LIB_IMG_SVC}" "${TARGET_IMAGIA_COMPOSE}" "${TARGET_IMAGIA_ENV}" "${TARGET_IMAGIA_SVC}"; do
  unlock_file "${f}"
done

# backup old files
for f in \
  "${TARGET_RCLONE_CONF}" "${TARGET_SYNC_SCRIPT}" \
  "${TARGET_MEMOS_BACKUP}" "${TARGET_MEMOS_UPLOAD}" "${TARGET_MEMOS_S3_BACKUP}" "${TARGET_MEMOS_ENV_S3}" "${TARGET_MEMOS_STORAGE_MIGRATE}" \
  "${TARGET_VIKUNJA_BACKUP}" "${TARGET_VIKUNJA_UPLOAD}" \
  "${TARGET_MOODBOARD_BACKUP_A}" "${TARGET_MOODBOARD_BACKUP_B}" \
  "${TARGET_MEMOS_BACKUP_SERVICE}" "${TARGET_MEMOS_BACKUP_TIMER}" \
  "${TARGET_MEMOS_S3_BACKUP_SERVICE}" "${TARGET_MEMOS_S3_BACKUP_TIMER}" \
  "${TARGET_MEMOS_COMPOSE}" "${TARGET_VIKUNJA_COMPOSE}" "${TARGET_MOODBOARD_COMPOSE}" "${TARGET_INSPIRATION_COMPOSE}" \
  "${TARGET_VIKUNJA_ENV}" "${TARGET_MOODBOARD_ENV}" "${TARGET_MOODBOARD_ENV_PROD}" "${TARGET_INSPIRATION_ENV}" "${TARGET_INSPIRATION_ENV_PROD}" "${TARGET_TWENTY_ENV}" \
  "${TARGET_MEMOS_SVC}" "${TARGET_VIKUNJA_SVC}" "${TARGET_MOODBOARD_SVC}" "${TARGET_INSPIRATION_SVC}" "${TARGET_TWENTY_SVC}" \
  "${TARGET_TWENTY_BACKUP_SVC}" "${TARGET_TWENTY_BACKUP_TMR}" \
  "${TARGET_RESTIC_MEMOS_BACKUP}" "${TARGET_RESTIC_VIKUNJA_BACKUP}" "${TARGET_RESTIC_MOODBOARD_BACKUP}" "${TARGET_RESTIC_INSPIRATION_BACKUP}" "${TARGET_RESTIC_TWENTY_BACKUP}" "${TARGET_RESTIC_GARAGE_BACKUP}" "${TARGET_RESTIC_PROMPT_LIB_IMG_BACKUP}" "${TARGET_RESTIC_IMAGIA_BACKUP}" "${TARGET_RESTIC_SMOKE_ALL}" "${TARGET_RESTIC_SNAPSHOTS_METRICS}" "${TARGET_RESTIC_SNAPSHOTS_METRICS_SVC}" "${TARGET_RESTIC_SNAPSHOTS_METRICS_TMR}" "${TARGET_NODE_EXPORTER_DEFAULT}" \
  "${TARGET_MEMOS_RESTIC_BACKUP_SVC}" "${TARGET_MEMOS_RESTIC_BACKUP_TMR}" "${TARGET_VIKUNJA_RESTIC_BACKUP_SVC}" "${TARGET_VIKUNJA_RESTIC_BACKUP_TMR}" \
  "${TARGET_MOODBOARD_RESTIC_BACKUP_SVC}" "${TARGET_MOODBOARD_RESTIC_BACKUP_TMR}" "${TARGET_INSPIRATION_RESTIC_BACKUP_SVC}" "${TARGET_INSPIRATION_RESTIC_BACKUP_TMR}" "${TARGET_TWENTY_RESTIC_BACKUP_SVC}" "${TARGET_TWENTY_RESTIC_BACKUP_TMR}" \
  "${TARGET_GARAGE_RESTIC_BACKUP_SVC}" "${TARGET_GARAGE_RESTIC_BACKUP_TMR}" "${TARGET_PROMPT_LIB_IMG_RESTIC_BACKUP_SVC}" "${TARGET_PROMPT_LIB_IMG_RESTIC_BACKUP_TMR}" "${TARGET_IMAGIA_RESTIC_BACKUP_SVC}" "${TARGET_IMAGIA_RESTIC_BACKUP_TMR}" \
  "${TARGET_GARAGE_COMPOSE}" "${TARGET_GARAGE_CONFIG}" "${TARGET_GARAGE_BOOTSTRAP}" "${TARGET_MEMOS_STORAGE_INIT}" \
  "${TARGET_MIMIFIT_RESOLVER_COMPOSE}" "${TARGET_MIMIFIT_RESOLVER_CONTAINERFILE}" "${TARGET_MIMIFIT_RESOLVER_PACKAGE_JSON}" "${TARGET_MIMIFIT_RESOLVER_SRC}" "${TARGET_MIMIFIT_RESOLVER_ENV}" "${TARGET_MIMIFIT_RESOLVER_SVC}" \
  "${TARGET_PROMPT_LIB_IMG_COMPOSE}" "${TARGET_PROMPT_LIB_IMG_ENV}" "${TARGET_PROMPT_LIB_IMG_SVC}" "${TARGET_IMAGIA_COMPOSE}" "${TARGET_IMAGIA_ENV}" "${TARGET_IMAGIA_SVC}" \
  "${LEGACY_GARAGE_CONFIG}"; do
  backup_if_exists "${f}"
done

# install files
run install -m 600 "${RCLONE_CONF_STAGE}" "${TARGET_RCLONE_CONF}"
run install -m 700 "${SYNC_SCRIPT_STAGE}" "${TARGET_SYNC_SCRIPT}"

run install -m 700 "${MEMOS_BACKUP_STAGE}" "${TARGET_MEMOS_BACKUP}"
run install -m 700 "${MEMOS_UPLOAD_STAGE}" "${TARGET_MEMOS_UPLOAD}"
run install -m 700 "${VIKUNJA_BACKUP_STAGE}" "${TARGET_VIKUNJA_BACKUP}"
run install -m 700 "${VIKUNJA_UPLOAD_STAGE}" "${TARGET_VIKUNJA_UPLOAD}"
run install -m 700 "${MOODBOARD_BACKUP_STAGE}" "${TARGET_MOODBOARD_BACKUP_A}"
run install -m 700 "${MOODBOARD_BACKUP_STAGE}" "${TARGET_MOODBOARD_BACKUP_B}"

run install -m 644 "${MEMOS_BACKUP_SERVICE_STAGE}" "${TARGET_MEMOS_BACKUP_SERVICE}"
run install -m 644 "${MEMOS_BACKUP_TIMER_STAGE}" "${TARGET_MEMOS_BACKUP_TIMER}"

run install -m 644 "${MEMOS_COMPOSE_STAGE}" "${TARGET_MEMOS_COMPOSE}"
run install -m 644 "${VIKUNJA_COMPOSE_STAGE}" "${TARGET_VIKUNJA_COMPOSE}"
run install -m 644 "${MOODBOARD_COMPOSE_STAGE}" "${TARGET_MOODBOARD_COMPOSE}"
run install -m 644 "${INSPIRATION_COMPOSE_STAGE}" "${TARGET_INSPIRATION_COMPOSE}"
run install -m 600 "${VIKUNJA_ENV_STAGE}" "${TARGET_VIKUNJA_ENV}"
run install -m 600 "${MOODBOARD_ENV_STAGE}" "${TARGET_MOODBOARD_ENV}"
run install -m 600 "${MOODBOARD_ENV_STAGE}" "${TARGET_MOODBOARD_ENV_PROD}"
run install -m 600 "${INSPIRATION_ENV_STAGE}" "${TARGET_INSPIRATION_ENV}"
run install -m 600 "${INSPIRATION_ENV_STAGE}" "${TARGET_INSPIRATION_ENV_PROD}"
run install -m 600 "${MEMOS_ENV_S3_STAGE}" "${TARGET_MEMOS_ENV_S3}"

run install -m 644 "${TWENTY_COMPOSE_STAGE}" "${TARGET_TWENTY_COMPOSE}"

run install -m 644 "${MEMOS_SERVICE_STAGE}" "${TARGET_MEMOS_SVC}"
run install -m 644 "${VIKUNJA_SERVICE_STAGE}" "${TARGET_VIKUNJA_SVC}"
run install -m 644 "${MOODBOARD_SERVICE_STAGE}" "${TARGET_MOODBOARD_SVC}"
run install -m 644 "${INSPIRATION_SERVICE_STAGE}" "${TARGET_INSPIRATION_SVC}"
run install -m 644 "${TWENTY_SVC_STAGE}" "${TARGET_TWENTY_SVC}"

# Seed Inspiration runtime-local state once, without overwriting future writes.
if [[ "${DRY_RUN}" -eq 1 ]]; then
  echo "[DRY-RUN] would seed ${TARGET_INSPIRATION_DIR}/assets and .local from /root/apps/moodboard when empty"
else
  if [[ -d /root/apps/moodboard/assets ]] && [[ -z "$(find "${TARGET_INSPIRATION_DIR}/assets" -mindepth 1 -maxdepth 1 2>/dev/null | head -n 1)" ]]; then
    cp -a /root/apps/moodboard/assets/. "${TARGET_INSPIRATION_DIR}/assets/"
  fi
  if [[ -d /root/apps/moodboard/.local ]] && [[ -z "$(find "${TARGET_INSPIRATION_DIR}/.local" -mindepth 1 -maxdepth 1 2>/dev/null | head -n 1)" ]]; then
    cp -a /root/apps/moodboard/.local/. "${TARGET_INSPIRATION_DIR}/.local/"
  fi
fi

# Twenty backup
run install -m 700 "${TWENTY_BACKUP_STAGE}" "${TARGET_TWENTY_BACKUP}"
run install -m 644 "${TWENTY_BACKUP_SVC_STAGE}" "${TARGET_TWENTY_BACKUP_SVC}"
run install -m 644 "${TWENTY_BACKUP_TMR_STAGE}" "${TARGET_TWENTY_BACKUP_TMR}"

# Restic
run install -m 600 "${RESTIC_ENV_STAGE}" "${TARGET_RESTIC_ENV}"
run install -m 700 "${RESTIC_INIT_STAGE}" "${TARGET_RESTIC_DIR}/init.sh"
run install -m 700 "${RESTIC_PRUNE_STAGE}" "${TARGET_RESTIC_PRUNE}"
run install -m 644 "${RESTIC_PRUNE_SVC_STAGE}" "${TARGET_RESTIC_PRUNE_SERVICE}"
run install -m 644 "${RESTIC_PRUNE_TMR_STAGE}" "${TARGET_RESTIC_PRUNE_TIMER}"
run install -m 700 "${RESTIC_RESTORE_STAGE}" "${TARGET_RESTIC_RESTORE}"
run install -m 700 "${RESTIC_RESTORE_STACK_STAGE}" "${TARGET_RESTIC_RESTORE_STACK}"
run install -m 700 "${RESTIC_MEMOS_BACKUP_STAGE}" "${TARGET_RESTIC_MEMOS_BACKUP}"
run install -m 700 "${RESTIC_VIKUNJA_BACKUP_STAGE}" "${TARGET_RESTIC_VIKUNJA_BACKUP}"
run install -m 700 "${RESTIC_MOODBOARD_BACKUP_STAGE}" "${TARGET_RESTIC_MOODBOARD_BACKUP}"
run install -m 700 "${RESTIC_INSPIRATION_BACKUP_STAGE}" "${TARGET_RESTIC_INSPIRATION_BACKUP}"
run install -m 700 "${RESTIC_TWENTY_BACKUP_STAGE}" "${TARGET_RESTIC_TWENTY_BACKUP}"
run install -m 700 "${RESTIC_GARAGE_BACKUP_STAGE}" "${TARGET_RESTIC_GARAGE_BACKUP}"
run install -m 700 "${RESTIC_PROMPT_LIB_IMG_BACKUP_STAGE}" "${TARGET_RESTIC_PROMPT_LIB_IMG_BACKUP}"
run install -m 700 "${RESTIC_IMAGIA_BACKUP_STAGE}" "${TARGET_RESTIC_IMAGIA_BACKUP}"
run install -m 700 "${RESTIC_SMOKE_ALL_STAGE}" "${TARGET_RESTIC_SMOKE_ALL}"
run install -m 700 "${RESTIC_SNAPSHOTS_METRICS_STAGE}" "${TARGET_RESTIC_SNAPSHOTS_METRICS}"
run install -m 644 "${RESTIC_SNAPSHOTS_METRICS_SVC_STAGE}" "${TARGET_RESTIC_SNAPSHOTS_METRICS_SVC}"
run install -m 644 "${RESTIC_SNAPSHOTS_METRICS_TMR_STAGE}" "${TARGET_RESTIC_SNAPSHOTS_METRICS_TMR}"
run install -m 644 "${NODE_EXPORTER_DEFAULT_STAGE}" "${TARGET_NODE_EXPORTER_DEFAULT}"
run install -m 644 "${MEMOS_RESTIC_BACKUP_SVC_STAGE}" "${TARGET_MEMOS_RESTIC_BACKUP_SVC}"
run install -m 644 "${MEMOS_RESTIC_BACKUP_TMR_STAGE}" "${TARGET_MEMOS_RESTIC_BACKUP_TMR}"
run install -m 644 "${VIKUNJA_RESTIC_BACKUP_SVC_STAGE}" "${TARGET_VIKUNJA_RESTIC_BACKUP_SVC}"
run install -m 644 "${VIKUNJA_RESTIC_BACKUP_TMR_STAGE}" "${TARGET_VIKUNJA_RESTIC_BACKUP_TMR}"
run install -m 644 "${MOODBOARD_RESTIC_BACKUP_SVC_STAGE}" "${TARGET_MOODBOARD_RESTIC_BACKUP_SVC}"
run install -m 644 "${MOODBOARD_RESTIC_BACKUP_TMR_STAGE}" "${TARGET_MOODBOARD_RESTIC_BACKUP_TMR}"
run install -m 644 "${INSPIRATION_RESTIC_BACKUP_SVC_STAGE}" "${TARGET_INSPIRATION_RESTIC_BACKUP_SVC}"
run install -m 644 "${INSPIRATION_RESTIC_BACKUP_TMR_STAGE}" "${TARGET_INSPIRATION_RESTIC_BACKUP_TMR}"
run install -m 644 "${TWENTY_RESTIC_BACKUP_SVC_STAGE}" "${TARGET_TWENTY_RESTIC_BACKUP_SVC}"
run install -m 644 "${TWENTY_RESTIC_BACKUP_TMR_STAGE}" "${TARGET_TWENTY_RESTIC_BACKUP_TMR}"
run install -m 644 "${GARAGE_RESTIC_BACKUP_SVC_STAGE}" "${TARGET_GARAGE_RESTIC_BACKUP_SVC}"
run install -m 644 "${GARAGE_RESTIC_BACKUP_TMR_STAGE}" "${TARGET_GARAGE_RESTIC_BACKUP_TMR}"
run install -m 644 "${PROMPT_LIB_IMG_RESTIC_BACKUP_SVC_STAGE}" "${TARGET_PROMPT_LIB_IMG_RESTIC_BACKUP_SVC}"
run install -m 644 "${PROMPT_LIB_IMG_RESTIC_BACKUP_TMR_STAGE}" "${TARGET_PROMPT_LIB_IMG_RESTIC_BACKUP_TMR}"
run install -m 644 "${IMAGIA_RESTIC_BACKUP_SVC_STAGE}" "${TARGET_IMAGIA_RESTIC_BACKUP_SVC}"
run install -m 644 "${IMAGIA_RESTIC_BACKUP_TMR_STAGE}" "${TARGET_IMAGIA_RESTIC_BACKUP_TMR}"

# Garage standalone
run install -m 644 "${GARAGE_COMPOSE_STAGE}" "${TARGET_GARAGE_COMPOSE}"
run install -m 600 "${GARAGE_CONFIG_STAGE}" "${TARGET_GARAGE_CONFIG}"
run install -m 700 "${GARAGE_BOOTSTRAP_STAGE}" "${TARGET_GARAGE_DIR}/garage-bootstrap.sh"
run install -m 700 "${MEMOS_STORAGE_INIT_STAGE}" "${TARGET_GARAGE_DIR}/memos-storage-init.sh"
run install -m 644 "${GARAGE_SERVICE_STAGE}" "${TARGET_GARAGE_SVC}"

run install -m 644 "${MIMIFIT_RESOLVER_COMPOSE_STAGE}" "${TARGET_MIMIFIT_RESOLVER_COMPOSE}"
run install -m 644 "${MIMIFIT_RESOLVER_CONTAINERFILE_STAGE}" "${TARGET_MIMIFIT_RESOLVER_CONTAINERFILE}"
run install -m 644 "${MIMIFIT_RESOLVER_PACKAGE_JSON_STAGE}" "${TARGET_MIMIFIT_RESOLVER_PACKAGE_JSON}"
run install -m 644 "${MIMIFIT_RESOLVER_SRC_STAGE}" "${TARGET_MIMIFIT_RESOLVER_SRC}"
run install -m 600 "${MIMIFIT_RESOLVER_ENV_STAGE}" "${TARGET_MIMIFIT_RESOLVER_ENV}"
run install -m 644 "${MIMIFIT_RESOLVER_SERVICE_STAGE}" "${TARGET_MIMIFIT_RESOLVER_SVC}"

run install -m 644 "${PROMPT_LIB_IMG_COMPOSE_STAGE}" "${TARGET_PROMPT_LIB_IMG_COMPOSE}"
run install -m 600 "${PROMPT_LIB_IMG_ENV_STAGE}" "${TARGET_PROMPT_LIB_IMG_ENV}"
run install -m 644 "${IMAGIA_COMPOSE_STAGE}" "${TARGET_IMAGIA_COMPOSE}"
run install -m 600 "${IMAGIA_ENV_STAGE}" "${TARGET_IMAGIA_ENV}"
run install -m 644 "${PROMPT_LIB_IMG_SERVICE_STAGE}" "${TARGET_PROMPT_LIB_IMG_SVC}"
run install -m 644 "${IMAGIA_SERVICE_STAGE}" "${TARGET_IMAGIA_SVC}"

# Seed Imagia runtime-local state once, without overwriting future writes.
if [[ "${DRY_RUN}" -eq 1 ]]; then
  echo "[DRY-RUN] would seed ${TARGET_IMAGIA_DIR}/.local from ${TARGET_PROMPT_LIB_IMG_DIR}/.local when empty"
else
  if [[ -d "${TARGET_PROMPT_LIB_IMG_DIR}/.local" ]] && [[ -z "$(find "${TARGET_IMAGIA_DIR}/.local" -mindepth 1 -maxdepth 1 2>/dev/null | head -n 1)" ]]; then
    cp -a "${TARGET_PROMPT_LIB_IMG_DIR}/.local/." "${TARGET_IMAGIA_DIR}/.local/"
  fi
fi

# Cleanup legacy source/build artifacts now that prompt-lib-img deploys immutable images.
unlock_file "${TARGET_PROMPT_LIB_IMG_DIR}/Containerfile"
unlock_file "${TARGET_PROMPT_LIB_IMG_DIR}/package.json"
unlock_file "${TARGET_PROMPT_LIB_IMG_DIR}/bun.lock"
unlock_file "${TARGET_PROMPT_LIB_IMG_DIR}/index.html"
unlock_file "${TARGET_PROMPT_LIB_IMG_DIR}/tsconfig.json"
unlock_file "${TARGET_PROMPT_LIB_IMG_DIR}/vite.config.ts"
run rm -rf "${TARGET_PROMPT_LIB_IMG_DIR}/server" "${TARGET_PROMPT_LIB_IMG_DIR}/src" "${TARGET_PROMPT_LIB_IMG_DIR}/assets"
run rm -f "${TARGET_PROMPT_LIB_IMG_DIR}/Containerfile" "${TARGET_PROMPT_LIB_IMG_DIR}/package.json" "${TARGET_PROMPT_LIB_IMG_DIR}/bun.lock" "${TARGET_PROMPT_LIB_IMG_DIR}/index.html" "${TARGET_PROMPT_LIB_IMG_DIR}/tsconfig.json" "${TARGET_PROMPT_LIB_IMG_DIR}/vite.config.ts"

# S3 backup + migrate scripts
run install -m 700 "${MEMOS_S3_BACKUP_STAGE}" "${TARGET_MEMOS_S3_BACKUP}"
run install -m 700 "${MEMOS_STORAGE_MIGRATE_STAGE}" "${TARGET_MEMOS_STORAGE_MIGRATE}"

# S3 backup timer + service
run install -m 644 "${MEMOS_S3_BACKUP_SVC_STAGE}" "${TARGET_MEMOS_S3_BACKUP_SERVICE}"
run install -m 644 "${MEMOS_S3_BACKUP_TMR_STAGE}" "${TARGET_MEMOS_S3_BACKUP_TIMER}"

# ── Garage data migration (one-time) ────────────────────────
# If Garage data exists in the old named volume but not in the new host path,
# migrate it before starting Garage.
if [[ "${DRY_RUN}" -eq 0 ]]; then
  VOL_PATH="/var/lib/containers/storage/volumes/${LEGACY_GARAGE_DATA_VOLUME}/_data"
  if [[ -d "${VOL_PATH}/data" ]] && [[ ! -d "${TARGET_GARAGE_DATA}/data" ]]; then
    echo "[MIGRATE] Copying Garage data from named volume to ${TARGET_GARAGE_DATA}/"
    cp -a "${VOL_PATH}/." "${TARGET_GARAGE_DATA}/"
    echo "[MIGRATE] Garage data migrated successfully"
  fi
fi

# lock critical files
lock_file "${TARGET_MEMOS_COMPOSE}" 444
lock_file "${TARGET_VIKUNJA_COMPOSE}" 444
lock_file "${TARGET_MOODBOARD_COMPOSE}" 444
lock_file "${TARGET_INSPIRATION_COMPOSE}" 444
lock_file "${TARGET_VIKUNJA_ENV}" 444
lock_file "${TARGET_MOODBOARD_ENV}" 444
lock_file "${TARGET_MOODBOARD_ENV_PROD}" 444
lock_file "${TARGET_INSPIRATION_ENV}" 444
lock_file "${TARGET_INSPIRATION_ENV_PROD}" 444
lock_file "${TARGET_MEMOS_SVC}" 444
lock_file "${TARGET_VIKUNJA_SVC}" 444
lock_file "${TARGET_MOODBOARD_SVC}" 444
lock_file "${TARGET_INSPIRATION_SVC}" 444
lock_file "${TARGET_GARAGE_COMPOSE}" 444
lock_file "${TARGET_GARAGE_CONFIG}" 444
lock_file "${TARGET_MIMIFIT_RESOLVER_COMPOSE}" 444
lock_file "${TARGET_MIMIFIT_RESOLVER_CONTAINERFILE}" 444
lock_file "${TARGET_MIMIFIT_RESOLVER_PACKAGE_JSON}" 444
lock_file "${TARGET_MIMIFIT_RESOLVER_SRC}" 444
lock_file "${TARGET_MIMIFIT_RESOLVER_ENV}" 444
lock_file "${TARGET_MIMIFIT_RESOLVER_SVC}" 444
lock_file "${TARGET_PROMPT_LIB_IMG_COMPOSE}" 444
lock_file "${TARGET_PROMPT_LIB_IMG_ENV}" 444
lock_file "${TARGET_IMAGIA_COMPOSE}" 444
lock_file "${TARGET_IMAGIA_ENV}" 444
lock_file "${TARGET_PROMPT_LIB_IMG_SVC}" 444
lock_file "${TARGET_IMAGIA_SVC}" 444
lock_file "${TARGET_MEMOS_ENV_S3}" 444
lock_file "${TARGET_TWENTY_COMPOSE}" 444
lock_file "${TARGET_TWENTY_ENV}" 444
lock_file "${TARGET_TWENTY_SVC}" 444
lock_file "${TARGET_TWENTY_BACKUP_SVC}" 444
lock_file "${TARGET_TWENTY_BACKUP_TMR}" 444
lock_file "${TARGET_RESTIC_ENV}" 444
lock_file "${TARGET_RESTIC_PRUNE_SERVICE}" 444
lock_file "${TARGET_RESTIC_PRUNE_TIMER}" 444
lock_file "${TARGET_RESTIC_RESTORE}" 444
lock_file "${TARGET_RESTIC_RESTORE_STACK}" 444
lock_file "${TARGET_RESTIC_MEMOS_BACKUP}" 444
lock_file "${TARGET_RESTIC_VIKUNJA_BACKUP}" 444
lock_file "${TARGET_RESTIC_MOODBOARD_BACKUP}" 444
lock_file "${TARGET_RESTIC_INSPIRATION_BACKUP}" 444
lock_file "${TARGET_RESTIC_TWENTY_BACKUP}" 444
lock_file "${TARGET_RESTIC_GARAGE_BACKUP}" 444
lock_file "${TARGET_RESTIC_PROMPT_LIB_IMG_BACKUP}" 444
lock_file "${TARGET_RESTIC_IMAGIA_BACKUP}" 444
lock_file "${TARGET_RESTIC_SMOKE_ALL}" 444
lock_file "${TARGET_RESTIC_SNAPSHOTS_METRICS}" 444
lock_file "${TARGET_RESTIC_SNAPSHOTS_METRICS_SVC}" 444
lock_file "${TARGET_RESTIC_SNAPSHOTS_METRICS_TMR}" 444
lock_file "${TARGET_NODE_EXPORTER_DEFAULT}" 444
lock_file "${TARGET_MEMOS_RESTIC_BACKUP_SVC}" 444
lock_file "${TARGET_MEMOS_RESTIC_BACKUP_TMR}" 444
lock_file "${TARGET_VIKUNJA_RESTIC_BACKUP_SVC}" 444
lock_file "${TARGET_VIKUNJA_RESTIC_BACKUP_TMR}" 444
lock_file "${TARGET_MOODBOARD_RESTIC_BACKUP_SVC}" 444
lock_file "${TARGET_MOODBOARD_RESTIC_BACKUP_TMR}" 444
lock_file "${TARGET_INSPIRATION_RESTIC_BACKUP_SVC}" 444
lock_file "${TARGET_INSPIRATION_RESTIC_BACKUP_TMR}" 444
lock_file "${TARGET_TWENTY_RESTIC_BACKUP_SVC}" 444
lock_file "${TARGET_TWENTY_RESTIC_BACKUP_TMR}" 444
lock_file "${TARGET_GARAGE_RESTIC_BACKUP_SVC}" 444
lock_file "${TARGET_GARAGE_RESTIC_BACKUP_TMR}" 444
lock_file "${TARGET_PROMPT_LIB_IMG_RESTIC_BACKUP_SVC}" 444
lock_file "${TARGET_PROMPT_LIB_IMG_RESTIC_BACKUP_TMR}" 444
lock_file "${TARGET_IMAGIA_RESTIC_BACKUP_SVC}" 444
lock_file "${TARGET_IMAGIA_RESTIC_BACKUP_TMR}" 444

# cron
CRON_LINE="$(cat "${CRON_LINE_STAGE}")"
CURRENT_CRON="$(mktemp)"
NEW_CRON="$(mktemp)"
trap 'rm -f "${CURRENT_CRON}" "${NEW_CRON}"' EXIT

crontab -l 2>/dev/null > "${CURRENT_CRON}" || true
grep -v "/root/sync-capsule.sh" "${CURRENT_CRON}" > "${NEW_CRON}" || true
printf "%s\n" "${CRON_LINE}" >> "${NEW_CRON}"

if [[ "${DRY_RUN}" -eq 1 ]]; then
  echo "[DRY-RUN] would install cron line: ${CRON_LINE}"
else
  crontab "${NEW_CRON}"
fi

# systemd
cleanup_legacy_pre_mimifit_resolver
if [[ "${DRY_RUN}" -eq 1 ]]; then
  echo "[DRY-RUN] would run: systemctl daemon-reload"
  echo "[DRY-RUN] would run: systemctl enable --now garage.service"
  echo "[DRY-RUN] would run: bash /root/apps/garage/garage-bootstrap.sh"
  echo "[DRY-RUN] would run: systemctl disable --now memos-backup.timer"
  echo "[DRY-RUN] would run: systemctl disable --now memos-s3-backup.timer"
  echo "[DRY-RUN] would run: systemctl disable --now twenty-backup.timer"
  echo "[DRY-RUN] would run: systemctl disable --now backup-moodboard.timer"
  echo "[DRY-RUN] would run: systemctl disable --now vikunja-backup.timer"
  echo "[DRY-RUN] would run: systemctl reset-failed memos-backup.timer memos-s3-backup.timer twenty-backup.timer backup-moodboard.timer vikunja-backup.timer"
  cleanup_unused_zfs_units
  echo "[DRY-RUN] would run: systemctl enable --now twenty.service"
  echo "[DRY-RUN] would run: systemctl enable --now memos-restic-backup.timer"
  echo "[DRY-RUN] would run: systemctl enable --now vikunja-restic-backup.timer"
  echo "[DRY-RUN] would run: systemctl disable --now moodboard-restic-backup.timer"
  echo "[DRY-RUN] would run: systemctl enable --now inspiration-restic-backup.timer"
  echo "[DRY-RUN] would run: systemctl enable --now twenty-restic-backup.timer"
  echo "[DRY-RUN] would run: systemctl enable --now garage-restic-backup.timer"
  echo "[DRY-RUN] would run: systemctl enable --now prompt-lib-img-restic-backup.timer"
  echo "[DRY-RUN] would run: systemctl enable --now imagia-restic-backup.timer"
  echo "[DRY-RUN] would run: systemctl enable --now restic-prune.timer"
  echo "[DRY-RUN] would run: systemctl enable --now restic-snapshots-metrics.timer"
  echo "[DRY-RUN] would run: systemctl restart prometheus-node-exporter"
  echo "[DRY-RUN] would run: systemctl enable --now memos.service"
  echo "[DRY-RUN] would run: systemctl enable --now vikunja.service"
  echo "[DRY-RUN] would run: systemctl disable --now moodboard.service"
  echo "[DRY-RUN] would run: systemctl enable --now inspiration.service"
  echo "[DRY-RUN] would run: systemctl restart inspiration.service"
  echo "[DRY-RUN] would run: systemctl enable --now mimifit-signed-url-resolver.service"
  echo "[DRY-RUN] would run: systemctl restart mimifit-signed-url-resolver.service"
  echo "[DRY-RUN] would run: systemctl enable --now prompt-lib-img.service"
  echo "[DRY-RUN] would run: systemctl restart prompt-lib-img.service"
  echo "[DRY-RUN] would run: systemctl enable --now imagia.service"
  echo "[DRY-RUN] would delete retired Moodboard local files, restic script, and systemd units"
else
  systemctl daemon-reload
  systemctl enable --now garage.service >/dev/null || true
  echo "[INFO] Waiting for Garage to be ready..."
  sleep 3
  bash /root/apps/garage/garage-bootstrap.sh
  systemctl disable --now memos-backup.timer >/dev/null 2>&1 || true
  systemctl disable --now memos-s3-backup.timer >/dev/null 2>&1 || true
  systemctl disable --now twenty-backup.timer >/dev/null 2>&1 || true
  systemctl disable --now backup-moodboard.timer >/dev/null 2>&1 || true
  systemctl disable --now vikunja-backup.timer >/dev/null 2>&1 || true
  systemctl reset-failed memos-backup.timer memos-s3-backup.timer twenty-backup.timer backup-moodboard.timer vikunja-backup.timer >/dev/null 2>&1 || true
  cleanup_unused_zfs_units
  systemctl enable --now memos.service >/dev/null || true
  systemctl enable --now twenty.service >/dev/null || true
  systemctl enable --now memos-restic-backup.timer >/dev/null
  systemctl enable --now vikunja-restic-backup.timer >/dev/null
  systemctl disable --now moodboard-restic-backup.timer >/dev/null 2>&1 || true
  systemctl enable --now inspiration-restic-backup.timer >/dev/null
  systemctl enable --now twenty-restic-backup.timer >/dev/null
  systemctl enable --now garage-restic-backup.timer >/dev/null
  systemctl enable --now prompt-lib-img-restic-backup.timer >/dev/null
  systemctl enable --now imagia-restic-backup.timer >/dev/null
  systemctl enable --now restic-prune.timer >/dev/null
  systemctl enable --now restic-snapshots-metrics.timer >/dev/null
  systemctl restart "${NODE_EXPORTER_SERVICE}" >/dev/null
  systemctl enable --now vikunja.service >/dev/null || true
  systemctl disable --now moodboard.service >/dev/null 2>&1 || true
  systemctl enable --now inspiration.service >/dev/null || true
  systemctl restart inspiration.service >/dev/null || true
  systemctl enable --now mimifit-signed-url-resolver.service >/dev/null || true
  systemctl restart mimifit-signed-url-resolver.service >/dev/null || true
  systemctl enable --now prompt-lib-img.service >/dev/null || true
  systemctl restart prompt-lib-img.service >/dev/null || true
  systemctl enable --now imagia.service >/dev/null || true
  systemctl disable --now moodboard.service moodboard-restic-backup.timer >/dev/null 2>&1 || true
  podman rm -f moodboard-app >/dev/null 2>&1 || true
  for p in /root/apps/moodboard/Containerfile /root/apps/moodboard/compose.yml /root/apps/moodboard/.env /root/apps/moodboard/.env.prod /root/apps/restic/moodboard-restic-backup.sh /etc/systemd/system/moodboard.service /etc/systemd/system/moodboard-restic-backup.service /etc/systemd/system/moodboard-restic-backup.timer; do
    [[ -e "${p}" ]] && chattr -i "${p}" 2>/dev/null || true
  done
  rm -rf /root/apps/moodboard /root/apps/restic/moodboard-restic-backup.sh /etc/systemd/system/moodboard.service /etc/systemd/system/moodboard-restic-backup.service /etc/systemd/system/moodboard-restic-backup.timer
  systemctl daemon-reload
fi

if [[ "${DRY_RUN}" -eq 1 ]]; then
  echo "[DRY-RUN] would run: rclone listremotes"
else
  rclone listremotes >/dev/null
fi

echo "[INFO] apply-remote completed (dry_run=${DRY_RUN})"