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

MEMOS_BACKUP_SERVICE_STAGE="${STAGE_DIR}/memos-backup.service"
MEMOS_BACKUP_TIMER_STAGE="${STAGE_DIR}/memos-backup.timer"

MEMOS_COMPOSE_STAGE="${STAGE_DIR}/memos-compose.yml"
MEMOS_ENV_STAGE="${STAGE_DIR}/memos.env"
INSPIRATION_COMPOSE_STAGE="${STAGE_DIR}/inspiration-compose.yml"
INSPIRATION_ENV_STAGE="${STAGE_DIR}/inspiration.env"

MEMOS_SERVICE_STAGE="${STAGE_DIR}/memos.service"
INSPIRATION_SERVICE_STAGE="${STAGE_DIR}/inspiration.service"

GARAGE_COMPOSE_STAGE="${STAGE_DIR}/garage-compose.yml"
GARAGE_CONFIG_STAGE="${STAGE_DIR}/garage-prod.toml"
GARAGE_SERVICE_STAGE="${STAGE_DIR}/garage.service"
GARAGE_BOOTSTRAP_STAGE="${STAGE_DIR}/garage-bootstrap.sh"
GARAGE_THUMBNAIL_BACKFILL_STAGE="${STAGE_DIR}/garage-thumbnail-backfill.sh"
GARAGE_THUMBNAIL_WORKER_CONTAINERFILE_STAGE="${STAGE_DIR}/garage-thumbnail-worker-Containerfile"
GARAGE_THUMBNAIL_WORKER_STAGE="${STAGE_DIR}/garage-thumbnail-worker.py"
GARAGE_THUMBNAIL_WORKER_ENV_STAGE="${STAGE_DIR}/garage-thumbnail-worker.env"
GARAGE_BOOTSTRAP_ENV_STAGE="${STAGE_DIR}/garage-bootstrap.env"
MIMIFIT_RESOLVER_COMPOSE_STAGE="${STAGE_DIR}/mimifit-signed-url-resolver-compose.yml"
MIMIFIT_RESOLVER_CONTAINERFILE_STAGE="${STAGE_DIR}/mimifit-signed-url-resolver-Containerfile"
MIMIFIT_RESOLVER_PACKAGE_JSON_STAGE="${STAGE_DIR}/mimifit-signed-url-resolver-package.json"
MIMIFIT_RESOLVER_SRC_STAGE="${STAGE_DIR}/mimifit-signed-url-resolver-index.ts"
MIMIFIT_RESOLVER_ENV_STAGE="${STAGE_DIR}/mimifit-signed-url-resolver.env"
MIMIFIT_RESOLVER_SERVICE_STAGE="${STAGE_DIR}/mimifit-signed-url-resolver.service"
IMAGIA_COMPOSE_STAGE="${STAGE_DIR}/imagia-compose.yml"
IMAGIA_ENV_STAGE="${STAGE_DIR}/imagia.env"
IMAGIA_SERVICE_STAGE="${STAGE_DIR}/imagia.service"
BRAND_COMPOSE_STAGE="${STAGE_DIR}/brand-compose.yml"
BRAND_ENV_STAGE="${STAGE_DIR}/brand.env"
BRAND_SERVICE_STAGE="${STAGE_DIR}/brand.service"
OSS_COMPOSE_STAGE="${STAGE_DIR}/oss-compose.yml"
OSS_ENV_STAGE="${STAGE_DIR}/oss.env"
OSS_SERVICE_STAGE="${STAGE_DIR}/oss.service"
CONTENT_COMPOSE_STAGE="${STAGE_DIR}/content-compose.yml"
CONTENT_ENV_STAGE="${STAGE_DIR}/content.env"
DASHBOARD_COMPOSE_STAGE="${STAGE_DIR}/dashboard-compose.yml"
DASHBOARD_ENV_STAGE="${STAGE_DIR}/dashboard.env"
DOCUMENTS_COMPOSE_STAGE="${STAGE_DIR}/documents-compose.yml"
DOCUMENTS_ENV_STAGE="${STAGE_DIR}/documents.env"
CONTENT_KIWI_CONFIG_STAGE="${STAGE_DIR}/content-kiwi-config.toml"
CONTENT_SERVICE_STAGE="${STAGE_DIR}/content.service"
CONTENT_PUBLISH_ENV_TEMPLATE_STAGE="${STAGE_DIR}/content-publish.env.template"
CONTENT_PUBLISH_SCRIPT_STAGE="${STAGE_DIR}/content-pull-publish.sh"
CONTENT_PUBLISH_STATUS_SCRIPT_STAGE="${STAGE_DIR}/content-publish-status.sh"
CONTENT_TRIGGER_PUBLISH_SCRIPT_STAGE="${STAGE_DIR}/content-trigger-publish.sh"
CONTENT_PUBLISH_SERVICE_STAGE="${STAGE_DIR}/content-publish.service"
CONTENT_PUBLISH_TIMER_STAGE="${STAGE_DIR}/content-publish.timer"
DASHBOARD_SERVICE_STAGE="${STAGE_DIR}/dashboard.service"
DOCUMENTS_SERVICE_STAGE="${STAGE_DIR}/documents.service"
ASTER_TASK_SCRIPT_STAGE="${STAGE_DIR}/aster-pi-task-run.sh"
GITEA_LARGE_RUNNER_CONFIG_STAGE="${STAGE_DIR}/gitea-large-runner-config.yaml"
GITEA_LARGE_RUNNER_ENV_TEMPLATE_STAGE="${STAGE_DIR}/gitea-large-runner.env.template"
GITEA_LARGE_RUNNER_ENV_STAGE="${STAGE_DIR}/gitea-large-runner.env"
GITEA_LARGE_RUNNER_PREPARE_STAGE="${STAGE_DIR}/gitea-large-runner-prepare-podman-api.sh"
GITEA_LARGE_RUNNER_BUILDKIT_CHECK_STAGE="${STAGE_DIR}/gitea-large-runner-check-buildkit-resource-limits.sh"
GITEA_LARGE_RUNNER_PODMAN_API_SERVICE_STAGE="${STAGE_DIR}/podman-api-large-runner.service"
GITEA_LARGE_RUNNER_SERVICE_STAGE="${STAGE_DIR}/podman-gitea-large-runner.service"
LOGIND_NO_SUSPEND_STAGE="${STAGE_DIR}/logind-10-server-no-suspend.conf"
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
RESTIC_INSPIRATION_BACKUP_STAGE="${STAGE_DIR}/inspiration-restic-backup.sh"
RESTIC_TWENTY_BACKUP_STAGE="${STAGE_DIR}/twenty-restic-backup.sh"
RESTIC_GARAGE_BACKUP_STAGE="${STAGE_DIR}/garage-restic-backup.sh"
RESTIC_IMAGIA_BACKUP_STAGE="${STAGE_DIR}/imagia-restic-backup.sh"
RESTIC_BRAND_BACKUP_STAGE="${STAGE_DIR}/brand-restic-backup.sh"
RESTIC_OSS_BACKUP_STAGE="${STAGE_DIR}/oss-restic-backup.sh"
RESTIC_SMOKE_ALL_STAGE="${STAGE_DIR}/restic-smoke-restore-all.sh"
RESTIC_SNAPSHOTS_METRICS_STAGE="${STAGE_DIR}/restic-snapshots-metrics.sh"
RESTIC_SNAPSHOTS_METRICS_SVC_STAGE="${STAGE_DIR}/restic-snapshots-metrics.service"
RESTIC_SNAPSHOTS_METRICS_TMR_STAGE="${STAGE_DIR}/restic-snapshots-metrics.timer"
NODE_EXPORTER_DEFAULT_STAGE="${STAGE_DIR}/prometheus-node-exporter.default"
MEMOS_RESTIC_BACKUP_SVC_STAGE="${STAGE_DIR}/memos-restic-backup.service"
MEMOS_RESTIC_BACKUP_TMR_STAGE="${STAGE_DIR}/memos-restic-backup.timer"
INSPIRATION_RESTIC_BACKUP_SVC_STAGE="${STAGE_DIR}/inspiration-restic-backup.service"
INSPIRATION_RESTIC_BACKUP_TMR_STAGE="${STAGE_DIR}/inspiration-restic-backup.timer"
TWENTY_RESTIC_BACKUP_SVC_STAGE="${STAGE_DIR}/twenty-restic-backup.service"
TWENTY_RESTIC_BACKUP_TMR_STAGE="${STAGE_DIR}/twenty-restic-backup.timer"
GARAGE_RESTIC_BACKUP_SVC_STAGE="${STAGE_DIR}/garage-restic-backup.service"
GARAGE_RESTIC_BACKUP_TMR_STAGE="${STAGE_DIR}/garage-restic-backup.timer"
IMAGIA_RESTIC_BACKUP_SVC_STAGE="${STAGE_DIR}/imagia-restic-backup.service"
IMAGIA_RESTIC_BACKUP_TMR_STAGE="${STAGE_DIR}/imagia-restic-backup.timer"
BRAND_RESTIC_BACKUP_SVC_STAGE="${STAGE_DIR}/brand-restic-backup.service"
BRAND_RESTIC_BACKUP_TMR_STAGE="${STAGE_DIR}/brand-restic-backup.timer"
OSS_RESTIC_BACKUP_SVC_STAGE="${STAGE_DIR}/oss-restic-backup.service"
OSS_RESTIC_BACKUP_TMR_STAGE="${STAGE_DIR}/oss-restic-backup.timer"

# Legacy Garage config path (for migration)

# Targets
TARGET_RCLONE_CONF="/root/.config/rclone/rclone.conf"
TARGET_SYNC_SCRIPT="/root/sync-capsule.sh"

TARGET_MEMOS_BACKUP="/root/apps/memos/scripts/backup.sh"
TARGET_MEMOS_UPLOAD="/root/apps/memos/scripts/upload-backups.sh"
TARGET_MEMOS_S3_BACKUP="/root/apps/memos/scripts/backup-s3.sh"
TARGET_MEMOS_ENV_S3="/root/apps/memos/.env.s3"
TARGET_MEMOS_STORAGE_MIGRATE="/root/apps/memos/scripts/migrate-to-s3.sh"

TARGET_MEMOS_BACKUP_SERVICE="/etc/systemd/system/memos-backup.service"
TARGET_MEMOS_BACKUP_TIMER="/etc/systemd/system/memos-backup.timer"
TARGET_MEMOS_S3_BACKUP_SERVICE="/etc/systemd/system/memos-s3-backup.service"
TARGET_MEMOS_S3_BACKUP_TIMER="/etc/systemd/system/memos-s3-backup.timer"

TARGET_MEMOS_COMPOSE="/root/apps/memos/compose.yml"
TARGET_MEMOS_ENV="/root/apps/memos/.env"
TARGET_INSPIRATION_DIR="/root/apps/inspiration"
TARGET_INSPIRATION_COMPOSE="/root/apps/inspiration/compose.yml"
TARGET_INSPIRATION_ENV="/root/apps/inspiration/.env"
TARGET_INSPIRATION_ENV_PROD="/root/apps/inspiration/.env.prod"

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
TARGET_RESTIC_INSPIRATION_BACKUP="/root/apps/restic/inspiration-restic-backup.sh"
TARGET_RESTIC_TWENTY_BACKUP="/root/apps/restic/twenty-restic-backup.sh"
TARGET_RESTIC_GARAGE_BACKUP="/root/apps/restic/garage-restic-backup.sh"
TARGET_RESTIC_IMAGIA_BACKUP="/root/apps/restic/imagia-restic-backup.sh"
TARGET_RESTIC_BRAND_BACKUP="/root/apps/restic/brand-restic-backup.sh"
TARGET_RESTIC_OSS_BACKUP="/root/apps/restic/oss-restic-backup.sh"
TARGET_RESTIC_SMOKE_ALL="/root/apps/restic/restic-smoke-restore-all.sh"
TARGET_RESTIC_SNAPSHOTS_METRICS="/root/apps/restic/restic-snapshots-metrics.sh"
TARGET_RESTIC_SNAPSHOTS_METRICS_SVC="/etc/systemd/system/restic-snapshots-metrics.service"
TARGET_RESTIC_SNAPSHOTS_METRICS_TMR="/etc/systemd/system/restic-snapshots-metrics.timer"
TARGET_NODE_EXPORTER_DEFAULT="/etc/default/prometheus-node-exporter"
TARGET_NODE_EXPORTER_TEXTFILE_DIR="/var/lib/prometheus/node-exporter"
TARGET_MEMOS_RESTIC_BACKUP_SVC="/etc/systemd/system/memos-restic-backup.service"
TARGET_MEMOS_RESTIC_BACKUP_TMR="/etc/systemd/system/memos-restic-backup.timer"
TARGET_INSPIRATION_RESTIC_BACKUP_SVC="/etc/systemd/system/inspiration-restic-backup.service"
TARGET_INSPIRATION_RESTIC_BACKUP_TMR="/etc/systemd/system/inspiration-restic-backup.timer"
TARGET_TWENTY_RESTIC_BACKUP_SVC="/etc/systemd/system/twenty-restic-backup.service"
TARGET_TWENTY_RESTIC_BACKUP_TMR="/etc/systemd/system/twenty-restic-backup.timer"
TARGET_GARAGE_RESTIC_BACKUP_SVC="/etc/systemd/system/garage-restic-backup.service"
TARGET_GARAGE_RESTIC_BACKUP_TMR="/etc/systemd/system/garage-restic-backup.timer"
TARGET_IMAGIA_RESTIC_BACKUP_SVC="/etc/systemd/system/imagia-restic-backup.service"
TARGET_IMAGIA_RESTIC_BACKUP_TMR="/etc/systemd/system/imagia-restic-backup.timer"
TARGET_BRAND_RESTIC_BACKUP_SVC="/etc/systemd/system/brand-restic-backup.service"
TARGET_BRAND_RESTIC_BACKUP_TMR="/etc/systemd/system/brand-restic-backup.timer"
TARGET_OSS_RESTIC_BACKUP_SVC="/etc/systemd/system/oss-restic-backup.service"
TARGET_OSS_RESTIC_BACKUP_TMR="/etc/systemd/system/oss-restic-backup.timer"

TARGET_MEMOS_SVC="/etc/systemd/system/memos.service"
TARGET_INSPIRATION_SVC="/etc/systemd/system/inspiration.service"

TARGET_GARAGE_DIR="/root/apps/garage"
TARGET_GARAGE_COMPOSE="/root/apps/garage/compose.yml"
TARGET_GARAGE_CONFIG="/root/apps/garage/garage-prod.toml"
TARGET_GARAGE_DATA="/root/apps/garage/data"
TARGET_GARAGE_SVC="/etc/systemd/system/garage.service"
TARGET_GARAGE_BOOTSTRAP="/root/apps/garage/garage-bootstrap.sh"
TARGET_GARAGE_THUMBNAIL_BACKFILL="/root/apps/garage/garage-thumbnail-backfill.sh"
TARGET_GARAGE_THUMBNAIL_WORKER_DIR="/root/apps/garage/thumbnail-worker"
TARGET_GARAGE_THUMBNAIL_WORKER_CONTAINERFILE="${TARGET_GARAGE_THUMBNAIL_WORKER_DIR}/Containerfile"
TARGET_GARAGE_THUMBNAIL_WORKER="${TARGET_GARAGE_THUMBNAIL_WORKER_DIR}/worker.py"
TARGET_GARAGE_THUMBNAIL_WORKER_ENV="${TARGET_GARAGE_THUMBNAIL_WORKER_DIR}/.env"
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

TARGET_IMAGIA_DIR="/root/apps/imagia"
TARGET_IMAGIA_COMPOSE="/root/apps/imagia/compose.yml"
TARGET_IMAGIA_ENV="/root/apps/imagia/.env"
TARGET_IMAGIA_SVC="/etc/systemd/system/imagia.service"
TARGET_BRAND_DIR="/root/apps/brand"
TARGET_BRAND_COMPOSE="/root/apps/brand/compose.yml"
TARGET_BRAND_ENV="/root/apps/brand/.env"
TARGET_BRAND_SVC="/etc/systemd/system/brand.service"
TARGET_OSS_DIR="/root/apps/oss"
TARGET_OSS_COMPOSE="/root/apps/oss/compose.yml"
TARGET_OSS_ENV="/root/apps/oss/.env"
TARGET_OSS_SVC="/etc/systemd/system/oss.service"
TARGET_OSS_OPS_INFRA_DIR="/root/apps/oss/ops/infra"
TARGET_OSS_ASTER_TASK_SCRIPT="${TARGET_OSS_OPS_INFRA_DIR}/hosts/aster/scripts/pi-task-run.sh"
TARGET_CONTENT_DIR="/root/apps/content"
TARGET_CONTENT_COMPOSE="${TARGET_CONTENT_DIR}/compose.yml"
TARGET_CONTENT_ENV="${TARGET_CONTENT_DIR}/.env"
TARGET_CONTENT_SVC="/etc/systemd/system/content.service"
TARGET_CONTENT_SCRIPTS_DIR="${TARGET_CONTENT_DIR}/scripts"
TARGET_CONTENT_KNOWLEDGE_DIR="${TARGET_CONTENT_DIR}/knowledge"
TARGET_CONTENT_SERVE_ROOT_DIR="${TARGET_CONTENT_DIR}/serve-root"
TARGET_CONTENT_KIWI_STATE_DIR="${TARGET_CONTENT_DIR}/kiwi-state"
TARGET_CONTENT_KIWI_CONFIG="${TARGET_CONTENT_KIWI_STATE_DIR}/config.toml"
TARGET_CONTENT_SURREAL_DIR="${TARGET_CONTENT_DIR}/surreal"
TARGET_CONTENT_PUBLISH_ENV_TEMPLATE="${TARGET_CONTENT_DIR}/publish.env.example"
TARGET_CONTENT_PUBLISH_SCRIPT="${TARGET_CONTENT_SCRIPTS_DIR}/content-pull-publish.sh"
TARGET_CONTENT_PUBLISH_STATUS_SCRIPT="${TARGET_CONTENT_SCRIPTS_DIR}/content-publish-status.sh"
TARGET_CONTENT_TRIGGER_PUBLISH_SCRIPT="${TARGET_CONTENT_SCRIPTS_DIR}/content-trigger-publish.sh"
TARGET_CONTENT_PUBLISH_SVC="/etc/systemd/system/content-publish.service"
TARGET_CONTENT_PUBLISH_TMR="/etc/systemd/system/content-publish.timer"
TARGET_DASHBOARD_DIR="/root/apps/dashboard"
TARGET_DASHBOARD_COMPOSE="${TARGET_DASHBOARD_DIR}/compose.yml"
TARGET_DASHBOARD_ENV="${TARGET_DASHBOARD_DIR}/.env"
TARGET_DASHBOARD_APPDATA="${TARGET_DASHBOARD_DIR}/appdata"
TARGET_DASHBOARD_SVC="/etc/systemd/system/dashboard.service"
TARGET_DOCUMENTS_DIR="/root/apps/documents"
TARGET_DOCUMENTS_COMPOSE="${TARGET_DOCUMENTS_DIR}/compose.yml"
TARGET_DOCUMENTS_ENV="${TARGET_DOCUMENTS_DIR}/.env"
TARGET_DOCUMENTS_GENERATED_DIR="${TARGET_DOCUMENTS_DIR}/generated"
TARGET_DOCUMENTS_SVC="/etc/systemd/system/documents.service"
LEGACY_PROGRAMS_DIR="/root/apps/programs"
LEGACY_PROGRAMS_GENERATED_DIR="${LEGACY_PROGRAMS_DIR}/generated"
LEGACY_PROGRAMS_SVC="/etc/systemd/system/programs.service"

TARGET_GITEA_LARGE_RUNNER_DIR="/root/runners/gitea-large-runner"
TARGET_GITEA_LARGE_RUNNER_DATA_DIR="${TARGET_GITEA_LARGE_RUNNER_DIR}/data"
TARGET_GITEA_LARGE_RUNNER_CONFIG="${TARGET_GITEA_LARGE_RUNNER_DATA_DIR}/config.yaml"
TARGET_GITEA_LARGE_RUNNER_ENV_TEMPLATE="${TARGET_GITEA_LARGE_RUNNER_DIR}/runner.env.template"
TARGET_GITEA_LARGE_RUNNER_ENV="${TARGET_GITEA_LARGE_RUNNER_DIR}/runner.env"
TARGET_GITEA_LARGE_RUNNER_PREPARE="${TARGET_GITEA_LARGE_RUNNER_DIR}/prepare-podman-api.sh"
TARGET_GITEA_LARGE_RUNNER_BUILDKIT_CHECK="${TARGET_GITEA_LARGE_RUNNER_DIR}/check-buildkit-resource-limits.sh"
TARGET_GITEA_LARGE_RUNNER_PODMAN_API_SERVICE="/etc/systemd/system/podman-api-large-runner.service"
TARGET_GITEA_LARGE_RUNNER_SERVICE="/etc/systemd/system/podman-gitea-large-runner.service"
TARGET_LOGIND_DROPIN_DIR="/etc/systemd/logind.conf.d"
TARGET_LOGIND_NO_SUSPEND="${TARGET_LOGIND_DROPIN_DIR}/10-server-no-suspend.conf"

BAK_DIR="/root/.bak"

NODE_EXPORTER_PKG="prometheus-node-exporter"
NODE_EXPORTER_SERVICE="prometheus-node-exporter"
SQLITE_PKG="sqlite3"
RSYNC_PKG="rsync"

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

documents_image_is_bootstrap() {
  grep -Eq '^DOCUMENTS_IMAGE=.*(@sha256:0{64}|:v0[.]0[.]0-bootstrap@)' "${DOCUMENTS_ENV_STAGE}"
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

cleanup_legacy_programs_runtime() {
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    echo "[DRY-RUN] would migrate generated artifacts from ${LEGACY_PROGRAMS_GENERATED_DIR}/ to ${TARGET_DOCUMENTS_GENERATED_DIR}/"
    echo "[DRY-RUN] would disable --now programs.service"
    echo "[DRY-RUN] would archive ${LEGACY_PROGRAMS_DIR} under ${BAK_DIR} and remove ${LEGACY_PROGRAMS_SVC}"
    echo "[DRY-RUN] would run: systemctl daemon-reload"
    return 0
  fi

  if [[ -d "${LEGACY_PROGRAMS_GENERATED_DIR}" ]]; then
    echo "[INFO] Migrating legacy Programs generated artifacts into Documents storage"
    mkdir -p "${TARGET_DOCUMENTS_GENERATED_DIR}"
    rsync -a --ignore-existing "${LEGACY_PROGRAMS_GENERATED_DIR}/" "${TARGET_DOCUMENTS_GENERATED_DIR}/"
  fi

  systemctl disable --now programs.service >/dev/null 2>&1 || true
  systemctl reset-failed programs.service >/dev/null 2>&1 || true

  unlock_file "${LEGACY_PROGRAMS_SVC}"
  if [[ -d "${LEGACY_PROGRAMS_DIR}" ]]; then
    find "${LEGACY_PROGRAMS_DIR}" -type f -exec chattr -i {} + 2>/dev/null || true
    find "${LEGACY_PROGRAMS_DIR}" -type f -exec chmod u+w {} + 2>/dev/null || true
    mkdir -p "${BAK_DIR}"
    mv "${LEGACY_PROGRAMS_DIR}" "${BAK_DIR}/root__apps__programs.dir-bak-${TS}"
  fi
  rm -f "${LEGACY_PROGRAMS_SVC}"
  systemctl daemon-reload >/dev/null 2>&1 || true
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

cleanup_vikunja() {
  local paths=(
    /root/apps/vikunja
    /root/apps/restic/vikunja-restic-backup.sh
    /etc/systemd/system/vikunja.service
    /etc/systemd/system/vikunja-backup.service
    /etc/systemd/system/vikunja-backup.timer
    /etc/systemd/system/vikunja-restic-backup.service
    /etc/systemd/system/vikunja-restic-backup.timer
    /var/log/vikunja-restic-backup.log
  )

  if [[ "${DRY_RUN}" -eq 1 ]]; then
    echo "[DRY-RUN] would disable --now vikunja.service vikunja-backup.timer vikunja-restic-backup.timer"
    echo "[DRY-RUN] would purge Debian package vikunja if installed"
    echo "[DRY-RUN] would remove podman container vikunja"
    echo "[DRY-RUN] would remove ${paths[*]}"
    return 0
  fi

  systemctl disable --now vikunja.service vikunja-backup.timer vikunja-restic-backup.timer >/dev/null 2>&1 || true
  systemctl reset-failed vikunja.service vikunja-backup.timer vikunja-restic-backup.timer vikunja-backup.service vikunja-restic-backup.service >/dev/null 2>&1 || true
  if dpkg -s vikunja >/dev/null 2>&1; then
    DEBIAN_FRONTEND=noninteractive apt-get purge -y vikunja >/dev/null
    DEBIAN_FRONTEND=noninteractive apt-get autoremove -y >/dev/null
  fi
  podman rm -f vikunja >/dev/null 2>&1 || true
  for p in "${paths[@]}"; do
    if [[ -e "${p}" ]]; then
      if [[ -d "${p}" ]]; then
        find "${p}" -exec chattr -i {} + 2>/dev/null || true
        find "${p}" -exec chmod u+w {} + 2>/dev/null || true
      else
        chattr -i "${p}" 2>/dev/null || true
        chmod u+w "${p}" 2>/dev/null || true
      fi
      rm -rf "${p}"
    fi
  done
  systemctl daemon-reload
}

# Validate stage files
for f in \
  "${RCLONE_CONF_STAGE}" "${SYNC_SCRIPT_STAGE}" "${CRON_LINE_STAGE}" \
  "${MEMOS_BACKUP_STAGE}" "${MEMOS_UPLOAD_STAGE}" \
  "${MEMOS_BACKUP_SERVICE_STAGE}" "${MEMOS_BACKUP_TIMER_STAGE}" \
  "${MEMOS_COMPOSE_STAGE}" "${MEMOS_ENV_STAGE}" "${INSPIRATION_COMPOSE_STAGE}" \
  "${INSPIRATION_ENV_STAGE}" \
  "${MEMOS_SERVICE_STAGE}" "${INSPIRATION_SERVICE_STAGE}" \
  "${GARAGE_COMPOSE_STAGE}" "${GARAGE_CONFIG_STAGE}" "${GARAGE_SERVICE_STAGE}" "${GARAGE_BOOTSTRAP_STAGE}" "${GARAGE_THUMBNAIL_BACKFILL_STAGE}" "${GARAGE_THUMBNAIL_WORKER_CONTAINERFILE_STAGE}" "${GARAGE_THUMBNAIL_WORKER_STAGE}" "${GARAGE_THUMBNAIL_WORKER_ENV_STAGE}" "${GARAGE_BOOTSTRAP_ENV_STAGE}" \
  "${MIMIFIT_RESOLVER_COMPOSE_STAGE}" "${MIMIFIT_RESOLVER_CONTAINERFILE_STAGE}" "${MIMIFIT_RESOLVER_PACKAGE_JSON_STAGE}" "${MIMIFIT_RESOLVER_SRC_STAGE}" "${MIMIFIT_RESOLVER_ENV_STAGE}" "${MIMIFIT_RESOLVER_SERVICE_STAGE}" \
  "${IMAGIA_COMPOSE_STAGE}" "${IMAGIA_ENV_STAGE}" "${IMAGIA_SERVICE_STAGE}" \
  "${BRAND_COMPOSE_STAGE}" "${BRAND_ENV_STAGE}" "${BRAND_SERVICE_STAGE}" \
  "${OSS_COMPOSE_STAGE}" "${OSS_ENV_STAGE}" "${OSS_SERVICE_STAGE}" "${CONTENT_COMPOSE_STAGE}" "${CONTENT_ENV_STAGE}" "${CONTENT_KIWI_CONFIG_STAGE}" "${CONTENT_SERVICE_STAGE}" "${DOCUMENTS_COMPOSE_STAGE}" "${DOCUMENTS_ENV_STAGE}" "${DOCUMENTS_SERVICE_STAGE}" "${CONTENT_PUBLISH_ENV_TEMPLATE_STAGE}" "${CONTENT_PUBLISH_SCRIPT_STAGE}" "${CONTENT_PUBLISH_STATUS_SCRIPT_STAGE}" "${CONTENT_TRIGGER_PUBLISH_SCRIPT_STAGE}" "${CONTENT_PUBLISH_SERVICE_STAGE}" "${CONTENT_PUBLISH_TIMER_STAGE}" "${ASTER_TASK_SCRIPT_STAGE}" \
  "${GITEA_LARGE_RUNNER_CONFIG_STAGE}" "${GITEA_LARGE_RUNNER_ENV_TEMPLATE_STAGE}" "${GITEA_LARGE_RUNNER_ENV_STAGE}" "${GITEA_LARGE_RUNNER_PREPARE_STAGE}" "${GITEA_LARGE_RUNNER_BUILDKIT_CHECK_STAGE}" "${GITEA_LARGE_RUNNER_PODMAN_API_SERVICE_STAGE}" "${GITEA_LARGE_RUNNER_SERVICE_STAGE}" "${LOGIND_NO_SUSPEND_STAGE}" \
  "${MEMOS_S3_BACKUP_STAGE}" "${MEMOS_ENV_S3_STAGE}" "${MEMOS_STORAGE_INIT_STAGE}" "${MEMOS_STORAGE_MIGRATE_STAGE}" \
  "${MEMOS_S3_BACKUP_SVC_STAGE}" "${MEMOS_S3_BACKUP_TMR_STAGE}" \
  "${TWENTY_COMPOSE_STAGE}" "${TWENTY_ENV_STAGE}" "${TWENTY_SVC_STAGE}" \
  "${TWENTY_BACKUP_STAGE}" "${TWENTY_BACKUP_SVC_STAGE}" "${TWENTY_BACKUP_TMR_STAGE}" \
  "${RESTIC_ENV_STAGE}" "${RESTIC_INIT_STAGE}" \
  "${RESTIC_PRUNE_STAGE}" "${RESTIC_PRUNE_SVC_STAGE}" "${RESTIC_PRUNE_TMR_STAGE}" \
  "${RESTIC_RESTORE_STAGE}" "${RESTIC_RESTORE_STACK_STAGE}" "${RESTIC_MEMOS_BACKUP_STAGE}" "${RESTIC_INSPIRATION_BACKUP_STAGE}" "${RESTIC_TWENTY_BACKUP_STAGE}" "${RESTIC_GARAGE_BACKUP_STAGE}" "${RESTIC_IMAGIA_BACKUP_STAGE}" "${RESTIC_BRAND_BACKUP_STAGE}" "${RESTIC_OSS_BACKUP_STAGE}" "${RESTIC_SMOKE_ALL_STAGE}" "${RESTIC_SNAPSHOTS_METRICS_STAGE}" "${RESTIC_SNAPSHOTS_METRICS_SVC_STAGE}" "${RESTIC_SNAPSHOTS_METRICS_TMR_STAGE}" "${NODE_EXPORTER_DEFAULT_STAGE}" \
  "${MEMOS_RESTIC_BACKUP_SVC_STAGE}" "${MEMOS_RESTIC_BACKUP_TMR_STAGE}" \
  "${INSPIRATION_RESTIC_BACKUP_SVC_STAGE}" "${INSPIRATION_RESTIC_BACKUP_TMR_STAGE}" "${TWENTY_RESTIC_BACKUP_SVC_STAGE}" "${TWENTY_RESTIC_BACKUP_TMR_STAGE}" "${GARAGE_RESTIC_BACKUP_SVC_STAGE}" "${GARAGE_RESTIC_BACKUP_TMR_STAGE}" "${IMAGIA_RESTIC_BACKUP_SVC_STAGE}" "${IMAGIA_RESTIC_BACKUP_TMR_STAGE}" "${BRAND_RESTIC_BACKUP_SVC_STAGE}" "${BRAND_RESTIC_BACKUP_TMR_STAGE}" "${OSS_RESTIC_BACKUP_SVC_STAGE}" "${OSS_RESTIC_BACKUP_TMR_STAGE}" ; do
  require_file "${f}"
done

# Ensure dirs
run mkdir -p /root/.config/rclone "${BAK_DIR}"
run chmod 700 /root/.config/rclone
run mkdir -p "${TARGET_GARAGE_THUMBNAIL_WORKER_DIR}"
run mkdir -p "${TARGET_BRAND_DIR}" "${TARGET_BRAND_DIR}/.local" "${TARGET_BRAND_DIR}/pocketbase/pb_data" "${TARGET_BRAND_DIR}/pocketbase/pb_migrations" "${TARGET_BRAND_DIR}/pocketbase/pb_hooks"
run mkdir -p "${TARGET_OSS_DIR}" "${TARGET_OSS_DIR}/data" "$(dirname "${TARGET_OSS_ASTER_TASK_SCRIPT}")"
run mkdir -p "${TARGET_CONTENT_DIR}" "${TARGET_CONTENT_SCRIPTS_DIR}" "${TARGET_CONTENT_KNOWLEDGE_DIR}" "${TARGET_CONTENT_SERVE_ROOT_DIR}" "${TARGET_CONTENT_KIWI_STATE_DIR}" "${TARGET_CONTENT_SURREAL_DIR}"
run mkdir -p "${TARGET_DASHBOARD_DIR}" "${TARGET_DASHBOARD_APPDATA}"
run mkdir -p "${TARGET_DOCUMENTS_DIR}" "${TARGET_DOCUMENTS_GENERATED_DIR}"
run mkdir -p "${TARGET_GITEA_LARGE_RUNNER_DIR}" "${TARGET_GITEA_LARGE_RUNNER_DATA_DIR}"
run mkdir -p "${TARGET_LOGIND_DROPIN_DIR}"

# Ensure packages/services
ensure_pkg_installed "${NODE_EXPORTER_PKG}"
ensure_pkg_installed "${SQLITE_PKG}"
ensure_pkg_installed "${RSYNC_PKG}"
ensure_pkg_installed "gum"
ensure_pkg_installed "git"
ensure_pkg_installed "just"
ensure_pkg_installed "python3-venv"
ensure_pkg_installed "python3-boto3"
ensure_pkg_installed "imagemagick"
if [[ "${DRY_RUN}" -eq 1 ]]; then
  echo "[DRY-RUN] would run: systemctl enable --now ${NODE_EXPORTER_SERVICE}"
else
  systemctl enable --now "${NODE_EXPORTER_SERVICE}" >/dev/null
fi

TS="$(date +%Y%m%d-%H%M%S)"

cleanup_legacy_programs_runtime

# unlock managed immutable files before replacing
for f in \
  "${TARGET_MEMOS_COMPOSE}" "${TARGET_MEMOS_ENV}" "${TARGET_INSPIRATION_COMPOSE}" \
  "${TARGET_INSPIRATION_ENV}" "${TARGET_INSPIRATION_ENV_PROD}" "${TARGET_MEMOS_ENV_S3}" \
  "${TARGET_TWENTY_COMPOSE}" "${TARGET_TWENTY_ENV}" "${TARGET_TWENTY_BACKUP}" \
  "${TARGET_MEMOS_SVC}" "${TARGET_INSPIRATION_SVC}" "${TARGET_TWENTY_SVC}" \
  "${TARGET_TWENTY_BACKUP_SVC}" "${TARGET_TWENTY_BACKUP_TMR}" "${TARGET_RESTIC_ENV}" \
  "${TARGET_RESTIC_PRUNE}" "${TARGET_RESTIC_PRUNE_SERVICE}" "${TARGET_RESTIC_PRUNE_TIMER}" "${TARGET_RESTIC_RESTORE}" "${TARGET_RESTIC_RESTORE_STACK}" \
  "${TARGET_RESTIC_MEMOS_BACKUP}" "${TARGET_RESTIC_INSPIRATION_BACKUP}" "${TARGET_RESTIC_TWENTY_BACKUP}" "${TARGET_RESTIC_GARAGE_BACKUP}" "${TARGET_RESTIC_IMAGIA_BACKUP}" "${TARGET_RESTIC_BRAND_BACKUP}" "${TARGET_RESTIC_OSS_BACKUP}" "${TARGET_RESTIC_SMOKE_ALL}" "${TARGET_RESTIC_SNAPSHOTS_METRICS}" "${TARGET_RESTIC_SNAPSHOTS_METRICS_SVC}" "${TARGET_RESTIC_SNAPSHOTS_METRICS_TMR}" "${TARGET_NODE_EXPORTER_DEFAULT}" \
  "${TARGET_MEMOS_RESTIC_BACKUP_SVC}" "${TARGET_MEMOS_RESTIC_BACKUP_TMR}" \
  "${TARGET_INSPIRATION_RESTIC_BACKUP_SVC}" "${TARGET_INSPIRATION_RESTIC_BACKUP_TMR}" "${TARGET_TWENTY_RESTIC_BACKUP_SVC}" "${TARGET_TWENTY_RESTIC_BACKUP_TMR}" \
  "${TARGET_GARAGE_RESTIC_BACKUP_SVC}" "${TARGET_GARAGE_RESTIC_BACKUP_TMR}" "${TARGET_IMAGIA_RESTIC_BACKUP_SVC}" "${TARGET_IMAGIA_RESTIC_BACKUP_TMR}" "${TARGET_BRAND_RESTIC_BACKUP_SVC}" "${TARGET_BRAND_RESTIC_BACKUP_TMR}" "${TARGET_OSS_RESTIC_BACKUP_SVC}" "${TARGET_OSS_RESTIC_BACKUP_TMR}" \
  "${TARGET_GARAGE_COMPOSE}" "${TARGET_GARAGE_CONFIG}" "${TARGET_GARAGE_SVC}" "${TARGET_GARAGE_THUMBNAIL_BACKFILL}" "${TARGET_GARAGE_THUMBNAIL_WORKER_CONTAINERFILE}" "${TARGET_GARAGE_THUMBNAIL_WORKER}" "${TARGET_GARAGE_THUMBNAIL_WORKER_ENV}" \
  "${TARGET_MIMIFIT_RESOLVER_COMPOSE}" "${TARGET_MIMIFIT_RESOLVER_CONTAINERFILE}" "${TARGET_MIMIFIT_RESOLVER_PACKAGE_JSON}" "${TARGET_MIMIFIT_RESOLVER_SRC}" "${TARGET_MIMIFIT_RESOLVER_ENV}" "${TARGET_MIMIFIT_RESOLVER_SVC}" \
  "${TARGET_IMAGIA_COMPOSE}" "${TARGET_IMAGIA_ENV}" "${TARGET_IMAGIA_SVC}" \
  "${TARGET_BRAND_COMPOSE}" "${TARGET_BRAND_ENV}" "${TARGET_BRAND_SVC}" \
  "${TARGET_OSS_COMPOSE}" "${TARGET_OSS_ENV}" "${TARGET_OSS_SVC}" "${TARGET_OSS_ASTER_TASK_SCRIPT}" \
  "${TARGET_CONTENT_COMPOSE}" "${TARGET_CONTENT_ENV}" "${TARGET_CONTENT_KIWI_CONFIG}" "${TARGET_CONTENT_SVC}" \
  "${TARGET_CONTENT_PUBLISH_ENV_TEMPLATE}" "${TARGET_CONTENT_PUBLISH_SCRIPT}" "${TARGET_CONTENT_PUBLISH_STATUS_SCRIPT}" "${TARGET_CONTENT_TRIGGER_PUBLISH_SCRIPT}" "${TARGET_CONTENT_PUBLISH_SVC}" "${TARGET_CONTENT_PUBLISH_TMR}" \
  "${TARGET_DASHBOARD_COMPOSE}" "${TARGET_DASHBOARD_ENV}" "${TARGET_DASHBOARD_SVC}" \
  "${TARGET_DOCUMENTS_COMPOSE}" "${TARGET_DOCUMENTS_ENV}" "${TARGET_DOCUMENTS_SVC}" \
  "${TARGET_GITEA_LARGE_RUNNER_CONFIG}" "${TARGET_GITEA_LARGE_RUNNER_ENV_TEMPLATE}" "${TARGET_GITEA_LARGE_RUNNER_ENV}" "${TARGET_GITEA_LARGE_RUNNER_PREPARE}" "${TARGET_GITEA_LARGE_RUNNER_BUILDKIT_CHECK}" "${TARGET_GITEA_LARGE_RUNNER_PODMAN_API_SERVICE}" "${TARGET_GITEA_LARGE_RUNNER_SERVICE}" "${TARGET_LOGIND_NO_SUSPEND}"; do
  unlock_file "${f}"
done

# backup old files
for f in \
  "${TARGET_RCLONE_CONF}" "${TARGET_SYNC_SCRIPT}" \
  "${TARGET_MEMOS_BACKUP}" "${TARGET_MEMOS_UPLOAD}" "${TARGET_MEMOS_S3_BACKUP}" "${TARGET_MEMOS_ENV_S3}" "${TARGET_MEMOS_STORAGE_MIGRATE}" \
  \
  \
  "${TARGET_MEMOS_BACKUP_SERVICE}" "${TARGET_MEMOS_BACKUP_TIMER}" \
  "${TARGET_MEMOS_S3_BACKUP_SERVICE}" "${TARGET_MEMOS_S3_BACKUP_TIMER}" \
  "${TARGET_MEMOS_COMPOSE}" "${TARGET_MEMOS_ENV}" "${TARGET_INSPIRATION_COMPOSE}" \
  "${TARGET_INSPIRATION_ENV}" "${TARGET_INSPIRATION_ENV_PROD}" "${TARGET_TWENTY_ENV}" \
  "${TARGET_MEMOS_SVC}" "${TARGET_INSPIRATION_SVC}" "${TARGET_TWENTY_SVC}" \
  "${TARGET_TWENTY_BACKUP_SVC}" "${TARGET_TWENTY_BACKUP_TMR}" \
  "${TARGET_RESTIC_MEMOS_BACKUP}" "${TARGET_RESTIC_INSPIRATION_BACKUP}" "${TARGET_RESTIC_TWENTY_BACKUP}" "${TARGET_RESTIC_GARAGE_BACKUP}" "${TARGET_RESTIC_IMAGIA_BACKUP}" "${TARGET_RESTIC_BRAND_BACKUP}" "${TARGET_RESTIC_OSS_BACKUP}" "${TARGET_RESTIC_SMOKE_ALL}" "${TARGET_RESTIC_SNAPSHOTS_METRICS}" "${TARGET_RESTIC_SNAPSHOTS_METRICS_SVC}" "${TARGET_RESTIC_SNAPSHOTS_METRICS_TMR}" "${TARGET_NODE_EXPORTER_DEFAULT}" \
  "${TARGET_MEMOS_RESTIC_BACKUP_SVC}" "${TARGET_MEMOS_RESTIC_BACKUP_TMR}" \
  "${TARGET_INSPIRATION_RESTIC_BACKUP_SVC}" "${TARGET_INSPIRATION_RESTIC_BACKUP_TMR}" "${TARGET_TWENTY_RESTIC_BACKUP_SVC}" "${TARGET_TWENTY_RESTIC_BACKUP_TMR}" \
  "${TARGET_GARAGE_RESTIC_BACKUP_SVC}" "${TARGET_GARAGE_RESTIC_BACKUP_TMR}" "${TARGET_IMAGIA_RESTIC_BACKUP_SVC}" "${TARGET_IMAGIA_RESTIC_BACKUP_TMR}" "${TARGET_BRAND_RESTIC_BACKUP_SVC}" "${TARGET_BRAND_RESTIC_BACKUP_TMR}" "${TARGET_OSS_RESTIC_BACKUP_SVC}" "${TARGET_OSS_RESTIC_BACKUP_TMR}" \
  "${TARGET_GARAGE_COMPOSE}" "${TARGET_GARAGE_CONFIG}" "${TARGET_GARAGE_BOOTSTRAP}" "${TARGET_GARAGE_THUMBNAIL_BACKFILL}" "${TARGET_GARAGE_THUMBNAIL_WORKER_CONTAINERFILE}" "${TARGET_GARAGE_THUMBNAIL_WORKER}" "${TARGET_GARAGE_THUMBNAIL_WORKER_ENV}" "${TARGET_MEMOS_STORAGE_INIT}" \
  "${TARGET_MIMIFIT_RESOLVER_COMPOSE}" "${TARGET_MIMIFIT_RESOLVER_CONTAINERFILE}" "${TARGET_MIMIFIT_RESOLVER_PACKAGE_JSON}" "${TARGET_MIMIFIT_RESOLVER_SRC}" "${TARGET_MIMIFIT_RESOLVER_ENV}" "${TARGET_MIMIFIT_RESOLVER_SVC}" \
  "${TARGET_IMAGIA_COMPOSE}" "${TARGET_IMAGIA_ENV}" "${TARGET_IMAGIA_SVC}" \
  "${TARGET_BRAND_COMPOSE}" "${TARGET_BRAND_ENV}" "${TARGET_BRAND_SVC}" \
  "${TARGET_OSS_COMPOSE}" "${TARGET_OSS_ENV}" "${TARGET_OSS_SVC}" "${TARGET_OSS_ASTER_TASK_SCRIPT}" \
  "${TARGET_CONTENT_COMPOSE}" "${TARGET_CONTENT_ENV}" "${TARGET_CONTENT_KIWI_CONFIG}" "${TARGET_CONTENT_SVC}" \
  "${TARGET_CONTENT_PUBLISH_ENV_TEMPLATE}" "${TARGET_CONTENT_PUBLISH_SCRIPT}" "${TARGET_CONTENT_PUBLISH_STATUS_SCRIPT}" "${TARGET_CONTENT_TRIGGER_PUBLISH_SCRIPT}" "${TARGET_CONTENT_PUBLISH_SVC}" "${TARGET_CONTENT_PUBLISH_TMR}" \
  "${TARGET_DASHBOARD_COMPOSE}" "${TARGET_DASHBOARD_ENV}" "${TARGET_DASHBOARD_SVC}" \
  "${TARGET_DOCUMENTS_COMPOSE}" "${TARGET_DOCUMENTS_ENV}" "${TARGET_DOCUMENTS_SVC}" \
  "${TARGET_GITEA_LARGE_RUNNER_CONFIG}" "${TARGET_GITEA_LARGE_RUNNER_ENV_TEMPLATE}" "${TARGET_GITEA_LARGE_RUNNER_ENV}" "${TARGET_GITEA_LARGE_RUNNER_PREPARE}" "${TARGET_GITEA_LARGE_RUNNER_BUILDKIT_CHECK}" "${TARGET_GITEA_LARGE_RUNNER_PODMAN_API_SERVICE}" "${TARGET_GITEA_LARGE_RUNNER_SERVICE}" "${TARGET_LOGIND_NO_SUSPEND}"; do
  backup_if_exists "${f}"
done

# install files
run install -m 600 "${RCLONE_CONF_STAGE}" "${TARGET_RCLONE_CONF}"
run install -m 700 "${SYNC_SCRIPT_STAGE}" "${TARGET_SYNC_SCRIPT}"

run install -m 700 "${MEMOS_BACKUP_STAGE}" "${TARGET_MEMOS_BACKUP}"
run install -m 700 "${MEMOS_UPLOAD_STAGE}" "${TARGET_MEMOS_UPLOAD}"

run install -m 644 "${MEMOS_BACKUP_SERVICE_STAGE}" "${TARGET_MEMOS_BACKUP_SERVICE}"
run install -m 644 "${MEMOS_BACKUP_TIMER_STAGE}" "${TARGET_MEMOS_BACKUP_TIMER}"

run install -m 644 "${MEMOS_COMPOSE_STAGE}" "${TARGET_MEMOS_COMPOSE}"
run install -m 600 "${MEMOS_ENV_STAGE}" "${TARGET_MEMOS_ENV}"
run install -m 644 "${INSPIRATION_COMPOSE_STAGE}" "${TARGET_INSPIRATION_COMPOSE}"
run install -m 600 "${INSPIRATION_ENV_STAGE}" "${TARGET_INSPIRATION_ENV}"
run install -m 600 "${INSPIRATION_ENV_STAGE}" "${TARGET_INSPIRATION_ENV_PROD}"
run install -m 600 "${MEMOS_ENV_S3_STAGE}" "${TARGET_MEMOS_ENV_S3}"

run install -m 644 "${TWENTY_COMPOSE_STAGE}" "${TARGET_TWENTY_COMPOSE}"

run install -m 644 "${MEMOS_SERVICE_STAGE}" "${TARGET_MEMOS_SVC}"
run install -m 644 "${INSPIRATION_SERVICE_STAGE}" "${TARGET_INSPIRATION_SVC}"
run install -m 644 "${TWENTY_SVC_STAGE}" "${TARGET_TWENTY_SVC}"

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
run install -m 700 "${RESTIC_INSPIRATION_BACKUP_STAGE}" "${TARGET_RESTIC_INSPIRATION_BACKUP}"
run install -m 700 "${RESTIC_TWENTY_BACKUP_STAGE}" "${TARGET_RESTIC_TWENTY_BACKUP}"
run install -m 700 "${RESTIC_GARAGE_BACKUP_STAGE}" "${TARGET_RESTIC_GARAGE_BACKUP}"
run install -m 700 "${RESTIC_IMAGIA_BACKUP_STAGE}" "${TARGET_RESTIC_IMAGIA_BACKUP}"
run install -m 700 "${RESTIC_BRAND_BACKUP_STAGE}" "${TARGET_RESTIC_BRAND_BACKUP}"
run install -m 700 "${RESTIC_OSS_BACKUP_STAGE}" "${TARGET_RESTIC_OSS_BACKUP}"
run install -m 700 "${RESTIC_SMOKE_ALL_STAGE}" "${TARGET_RESTIC_SMOKE_ALL}"
run install -m 700 "${RESTIC_SNAPSHOTS_METRICS_STAGE}" "${TARGET_RESTIC_SNAPSHOTS_METRICS}"
run install -m 644 "${RESTIC_SNAPSHOTS_METRICS_SVC_STAGE}" "${TARGET_RESTIC_SNAPSHOTS_METRICS_SVC}"
run install -m 644 "${RESTIC_SNAPSHOTS_METRICS_TMR_STAGE}" "${TARGET_RESTIC_SNAPSHOTS_METRICS_TMR}"
run install -m 644 "${NODE_EXPORTER_DEFAULT_STAGE}" "${TARGET_NODE_EXPORTER_DEFAULT}"
run install -m 644 "${MEMOS_RESTIC_BACKUP_SVC_STAGE}" "${TARGET_MEMOS_RESTIC_BACKUP_SVC}"
run install -m 644 "${MEMOS_RESTIC_BACKUP_TMR_STAGE}" "${TARGET_MEMOS_RESTIC_BACKUP_TMR}"
run install -m 644 "${INSPIRATION_RESTIC_BACKUP_SVC_STAGE}" "${TARGET_INSPIRATION_RESTIC_BACKUP_SVC}"
run install -m 644 "${INSPIRATION_RESTIC_BACKUP_TMR_STAGE}" "${TARGET_INSPIRATION_RESTIC_BACKUP_TMR}"
run install -m 644 "${TWENTY_RESTIC_BACKUP_SVC_STAGE}" "${TARGET_TWENTY_RESTIC_BACKUP_SVC}"
run install -m 644 "${TWENTY_RESTIC_BACKUP_TMR_STAGE}" "${TARGET_TWENTY_RESTIC_BACKUP_TMR}"
run install -m 644 "${GARAGE_RESTIC_BACKUP_SVC_STAGE}" "${TARGET_GARAGE_RESTIC_BACKUP_SVC}"
run install -m 644 "${GARAGE_RESTIC_BACKUP_TMR_STAGE}" "${TARGET_GARAGE_RESTIC_BACKUP_TMR}"
run install -m 644 "${IMAGIA_RESTIC_BACKUP_SVC_STAGE}" "${TARGET_IMAGIA_RESTIC_BACKUP_SVC}"
run install -m 644 "${IMAGIA_RESTIC_BACKUP_TMR_STAGE}" "${TARGET_IMAGIA_RESTIC_BACKUP_TMR}"
run install -m 644 "${BRAND_RESTIC_BACKUP_SVC_STAGE}" "${TARGET_BRAND_RESTIC_BACKUP_SVC}"
run install -m 644 "${BRAND_RESTIC_BACKUP_TMR_STAGE}" "${TARGET_BRAND_RESTIC_BACKUP_TMR}"
run install -m 644 "${OSS_RESTIC_BACKUP_SVC_STAGE}" "${TARGET_OSS_RESTIC_BACKUP_SVC}"
run install -m 644 "${OSS_RESTIC_BACKUP_TMR_STAGE}" "${TARGET_OSS_RESTIC_BACKUP_TMR}"

# Garage standalone
run install -m 644 "${GARAGE_COMPOSE_STAGE}" "${TARGET_GARAGE_COMPOSE}"
run install -m 600 "${GARAGE_CONFIG_STAGE}" "${TARGET_GARAGE_CONFIG}"
run install -m 700 "${GARAGE_BOOTSTRAP_STAGE}" "${TARGET_GARAGE_DIR}/garage-bootstrap.sh"
run install -m 700 "${GARAGE_THUMBNAIL_BACKFILL_STAGE}" "${TARGET_GARAGE_THUMBNAIL_BACKFILL}"
run install -m 644 "${GARAGE_THUMBNAIL_WORKER_CONTAINERFILE_STAGE}" "${TARGET_GARAGE_THUMBNAIL_WORKER_CONTAINERFILE}"
run install -m 755 "${GARAGE_THUMBNAIL_WORKER_STAGE}" "${TARGET_GARAGE_THUMBNAIL_WORKER}"
run install -m 600 "${GARAGE_THUMBNAIL_WORKER_ENV_STAGE}" "${TARGET_GARAGE_THUMBNAIL_WORKER_ENV}"
run install -m 700 "${MEMOS_STORAGE_INIT_STAGE}" "${TARGET_GARAGE_DIR}/memos-storage-init.sh"
run install -m 644 "${GARAGE_SERVICE_STAGE}" "${TARGET_GARAGE_SVC}"

run install -m 644 "${MIMIFIT_RESOLVER_COMPOSE_STAGE}" "${TARGET_MIMIFIT_RESOLVER_COMPOSE}"
run install -m 644 "${MIMIFIT_RESOLVER_CONTAINERFILE_STAGE}" "${TARGET_MIMIFIT_RESOLVER_CONTAINERFILE}"
run install -m 644 "${MIMIFIT_RESOLVER_PACKAGE_JSON_STAGE}" "${TARGET_MIMIFIT_RESOLVER_PACKAGE_JSON}"
run install -m 644 "${MIMIFIT_RESOLVER_SRC_STAGE}" "${TARGET_MIMIFIT_RESOLVER_SRC}"
run install -m 600 "${MIMIFIT_RESOLVER_ENV_STAGE}" "${TARGET_MIMIFIT_RESOLVER_ENV}"
run install -m 644 "${MIMIFIT_RESOLVER_SERVICE_STAGE}" "${TARGET_MIMIFIT_RESOLVER_SVC}"

run install -m 644 "${IMAGIA_COMPOSE_STAGE}" "${TARGET_IMAGIA_COMPOSE}"
run install -m 600 "${IMAGIA_ENV_STAGE}" "${TARGET_IMAGIA_ENV}"
run install -m 644 "${IMAGIA_SERVICE_STAGE}" "${TARGET_IMAGIA_SVC}"
run install -m 644 "${BRAND_COMPOSE_STAGE}" "${TARGET_BRAND_COMPOSE}"
run install -m 600 "${BRAND_ENV_STAGE}" "${TARGET_BRAND_ENV}"
run install -m 644 "${BRAND_SERVICE_STAGE}" "${TARGET_BRAND_SVC}"
run install -m 644 "${OSS_COMPOSE_STAGE}" "${TARGET_OSS_COMPOSE}"
run install -m 600 "${OSS_ENV_STAGE}" "${TARGET_OSS_ENV}"
run install -m 644 "${OSS_SERVICE_STAGE}" "${TARGET_OSS_SVC}"
run install -m 644 "${CONTENT_COMPOSE_STAGE}" "${TARGET_CONTENT_COMPOSE}"
run install -m 600 "${CONTENT_ENV_STAGE}" "${TARGET_CONTENT_ENV}"
run install -m 644 "${DASHBOARD_COMPOSE_STAGE}" "${TARGET_DASHBOARD_COMPOSE}"
run install -m 600 "${DASHBOARD_ENV_STAGE}" "${TARGET_DASHBOARD_ENV}"
run install -m 644 "${DOCUMENTS_COMPOSE_STAGE}" "${TARGET_DOCUMENTS_COMPOSE}"
run install -m 600 "${DOCUMENTS_ENV_STAGE}" "${TARGET_DOCUMENTS_ENV}"
run install -m 644 "${CONTENT_KIWI_CONFIG_STAGE}" "${TARGET_CONTENT_KIWI_CONFIG}"
run install -m 644 "${CONTENT_SERVICE_STAGE}" "${TARGET_CONTENT_SVC}"
run install -m 644 "${CONTENT_PUBLISH_ENV_TEMPLATE_STAGE}" "${TARGET_CONTENT_PUBLISH_ENV_TEMPLATE}"
run install -m 700 "${CONTENT_PUBLISH_SCRIPT_STAGE}" "${TARGET_CONTENT_PUBLISH_SCRIPT}"
run install -m 700 "${CONTENT_PUBLISH_STATUS_SCRIPT_STAGE}" "${TARGET_CONTENT_PUBLISH_STATUS_SCRIPT}"
run install -m 700 "${CONTENT_TRIGGER_PUBLISH_SCRIPT_STAGE}" "${TARGET_CONTENT_TRIGGER_PUBLISH_SCRIPT}"
run install -m 644 "${CONTENT_PUBLISH_SERVICE_STAGE}" "${TARGET_CONTENT_PUBLISH_SVC}"
run install -m 644 "${CONTENT_PUBLISH_TIMER_STAGE}" "${TARGET_CONTENT_PUBLISH_TMR}"
run install -m 644 "${DASHBOARD_SERVICE_STAGE}" "${TARGET_DASHBOARD_SVC}"
run install -m 644 "${DOCUMENTS_SERVICE_STAGE}" "${TARGET_DOCUMENTS_SVC}"
run install -m 755 "${ASTER_TASK_SCRIPT_STAGE}" "${TARGET_OSS_ASTER_TASK_SCRIPT}"
run install -m 644 "${GITEA_LARGE_RUNNER_CONFIG_STAGE}" "${TARGET_GITEA_LARGE_RUNNER_CONFIG}"
run install -m 600 "${GITEA_LARGE_RUNNER_ENV_TEMPLATE_STAGE}" "${TARGET_GITEA_LARGE_RUNNER_ENV_TEMPLATE}"
run install -m 600 "${GITEA_LARGE_RUNNER_ENV_STAGE}" "${TARGET_GITEA_LARGE_RUNNER_ENV}"
run install -m 700 "${GITEA_LARGE_RUNNER_PREPARE_STAGE}" "${TARGET_GITEA_LARGE_RUNNER_PREPARE}"
run install -m 700 "${GITEA_LARGE_RUNNER_BUILDKIT_CHECK_STAGE}" "${TARGET_GITEA_LARGE_RUNNER_BUILDKIT_CHECK}"
run install -m 644 "${GITEA_LARGE_RUNNER_PODMAN_API_SERVICE_STAGE}" "${TARGET_GITEA_LARGE_RUNNER_PODMAN_API_SERVICE}"
run install -m 644 "${GITEA_LARGE_RUNNER_SERVICE_STAGE}" "${TARGET_GITEA_LARGE_RUNNER_SERVICE}"
run install -m 644 "${LOGIND_NO_SUSPEND_STAGE}" "${TARGET_LOGIND_NO_SUSPEND}"

# S3 backup + migrate scripts
run install -m 700 "${MEMOS_S3_BACKUP_STAGE}" "${TARGET_MEMOS_S3_BACKUP}"
run install -m 700 "${MEMOS_STORAGE_MIGRATE_STAGE}" "${TARGET_MEMOS_STORAGE_MIGRATE}"

# S3 backup timer + service
run install -m 644 "${MEMOS_S3_BACKUP_SVC_STAGE}" "${TARGET_MEMOS_S3_BACKUP_SERVICE}"
run install -m 644 "${MEMOS_S3_BACKUP_TMR_STAGE}" "${TARGET_MEMOS_S3_BACKUP_TIMER}"

# lock critical files
lock_file "${TARGET_MEMOS_COMPOSE}" 444
lock_file "${TARGET_MEMOS_ENV}" 444
lock_file "${TARGET_INSPIRATION_COMPOSE}" 444
lock_file "${TARGET_INSPIRATION_ENV}" 444
lock_file "${TARGET_INSPIRATION_ENV_PROD}" 444
lock_file "${TARGET_MEMOS_SVC}" 444
lock_file "${TARGET_INSPIRATION_SVC}" 444
lock_file "${TARGET_GARAGE_COMPOSE}" 444
lock_file "${TARGET_GARAGE_CONFIG}" 444
lock_file "${TARGET_GARAGE_THUMBNAIL_BACKFILL}" 555
lock_file "${TARGET_GARAGE_THUMBNAIL_WORKER_CONTAINERFILE}" 444
lock_file "${TARGET_GARAGE_THUMBNAIL_WORKER}" 555
lock_file "${TARGET_GARAGE_THUMBNAIL_WORKER_ENV}" 400
lock_file "${TARGET_MIMIFIT_RESOLVER_COMPOSE}" 444
lock_file "${TARGET_MIMIFIT_RESOLVER_CONTAINERFILE}" 444
lock_file "${TARGET_MIMIFIT_RESOLVER_PACKAGE_JSON}" 444
lock_file "${TARGET_MIMIFIT_RESOLVER_SRC}" 444
lock_file "${TARGET_MIMIFIT_RESOLVER_ENV}" 444
lock_file "${TARGET_MIMIFIT_RESOLVER_SVC}" 444
lock_file "${TARGET_IMAGIA_COMPOSE}" 444
lock_file "${TARGET_IMAGIA_ENV}" 444
lock_file "${TARGET_IMAGIA_SVC}" 444
lock_file "${TARGET_BRAND_COMPOSE}" 444
lock_file "${TARGET_BRAND_ENV}" 444
lock_file "${TARGET_BRAND_SVC}" 444
lock_file "${TARGET_OSS_COMPOSE}" 444
lock_file "${TARGET_OSS_ENV}" 444
lock_file "${TARGET_OSS_SVC}" 444
lock_file "${TARGET_OSS_ASTER_TASK_SCRIPT}" 444
lock_file "${TARGET_CONTENT_COMPOSE}" 444
lock_file "${TARGET_CONTENT_ENV}" 444
lock_file "${TARGET_CONTENT_KIWI_CONFIG}" 444
lock_file "${TARGET_CONTENT_SVC}" 444
lock_file "${TARGET_CONTENT_PUBLISH_ENV_TEMPLATE}" 444
lock_file "${TARGET_CONTENT_PUBLISH_SCRIPT}" 555
lock_file "${TARGET_CONTENT_PUBLISH_STATUS_SCRIPT}" 555
lock_file "${TARGET_CONTENT_TRIGGER_PUBLISH_SCRIPT}" 555
lock_file "${TARGET_CONTENT_PUBLISH_SVC}" 444
lock_file "${TARGET_CONTENT_PUBLISH_TMR}" 444
lock_file "${TARGET_DASHBOARD_COMPOSE}" 444
lock_file "${TARGET_DASHBOARD_ENV}" 400
lock_file "${TARGET_DASHBOARD_SVC}" 444
lock_file "${TARGET_DOCUMENTS_COMPOSE}" 444
lock_file "${TARGET_DOCUMENTS_ENV}" 444
lock_file "${TARGET_DOCUMENTS_SVC}" 444
lock_file "${TARGET_GITEA_LARGE_RUNNER_CONFIG}" 444
lock_file "${TARGET_GITEA_LARGE_RUNNER_ENV_TEMPLATE}" 400
lock_file "${TARGET_GITEA_LARGE_RUNNER_ENV}" 400
lock_file "${TARGET_GITEA_LARGE_RUNNER_PREPARE}" 555
lock_file "${TARGET_GITEA_LARGE_RUNNER_BUILDKIT_CHECK}" 555
lock_file "${TARGET_GITEA_LARGE_RUNNER_PODMAN_API_SERVICE}" 444
lock_file "${TARGET_GITEA_LARGE_RUNNER_SERVICE}" 444
lock_file "${TARGET_LOGIND_NO_SUSPEND}" 444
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
lock_file "${TARGET_RESTIC_INSPIRATION_BACKUP}" 444
lock_file "${TARGET_RESTIC_TWENTY_BACKUP}" 444
lock_file "${TARGET_RESTIC_GARAGE_BACKUP}" 444
lock_file "${TARGET_RESTIC_IMAGIA_BACKUP}" 444
lock_file "${TARGET_RESTIC_BRAND_BACKUP}" 444
lock_file "${TARGET_RESTIC_OSS_BACKUP}" 444
lock_file "${TARGET_RESTIC_SMOKE_ALL}" 444
lock_file "${TARGET_RESTIC_SNAPSHOTS_METRICS}" 444
lock_file "${TARGET_RESTIC_SNAPSHOTS_METRICS_SVC}" 444
lock_file "${TARGET_RESTIC_SNAPSHOTS_METRICS_TMR}" 444
lock_file "${TARGET_NODE_EXPORTER_DEFAULT}" 444
lock_file "${TARGET_MEMOS_RESTIC_BACKUP_SVC}" 444
lock_file "${TARGET_MEMOS_RESTIC_BACKUP_TMR}" 444
lock_file "${TARGET_INSPIRATION_RESTIC_BACKUP_SVC}" 444
lock_file "${TARGET_INSPIRATION_RESTIC_BACKUP_TMR}" 444
lock_file "${TARGET_TWENTY_RESTIC_BACKUP_SVC}" 444
lock_file "${TARGET_TWENTY_RESTIC_BACKUP_TMR}" 444
lock_file "${TARGET_GARAGE_RESTIC_BACKUP_SVC}" 444
lock_file "${TARGET_GARAGE_RESTIC_BACKUP_TMR}" 444
lock_file "${TARGET_IMAGIA_RESTIC_BACKUP_SVC}" 444
lock_file "${TARGET_IMAGIA_RESTIC_BACKUP_TMR}" 444
lock_file "${TARGET_BRAND_RESTIC_BACKUP_SVC}" 444
lock_file "${TARGET_BRAND_RESTIC_BACKUP_TMR}" 444
lock_file "${TARGET_OSS_RESTIC_BACKUP_SVC}" 444
lock_file "${TARGET_OSS_RESTIC_BACKUP_TMR}" 444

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
cleanup_vikunja
if [[ "${DRY_RUN}" -eq 1 ]]; then
  echo "[DRY-RUN] would run: podman network create --ignore memos_default"
  echo "[DRY-RUN] would run: systemctl daemon-reload"
  echo "[DRY-RUN] would run: systemctl reload-or-restart systemd-logind.service"
  echo "[DRY-RUN] would run: systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target"
  echo "[DRY-RUN] would run: systemctl reset-failed sleep.target suspend.target hibernate.target hybrid-sleep.target"
  echo "[DRY-RUN] would run: systemctl enable --now garage.service"
  echo "[DRY-RUN] would run: systemctl restart garage.service"
  echo "[DRY-RUN] would run: podman network exists garage_default || podman network create --ignore garage_default"
  echo "[DRY-RUN] would run: bash /root/apps/garage/garage-bootstrap.sh"
  echo "[DRY-RUN] would run: systemctl disable --now memos-backup.timer"
  echo "[DRY-RUN] would run: systemctl disable --now memos-s3-backup.timer"
  echo "[DRY-RUN] would run: systemctl disable --now twenty-backup.timer"
  echo "[DRY-RUN] would run: systemctl reset-failed memos-backup.timer memos-s3-backup.timer twenty-backup.timer"
  cleanup_unused_zfs_units
  echo "[DRY-RUN] would run: systemctl enable --now twenty.service"
  echo "[DRY-RUN] would run: systemctl enable --now memos-restic-backup.timer"
  echo "[DRY-RUN] would run: systemctl enable --now inspiration-restic-backup.timer"
  echo "[DRY-RUN] would run: systemctl enable --now twenty-restic-backup.timer"
  echo "[DRY-RUN] would run: systemctl enable --now garage-restic-backup.timer"
  echo "[DRY-RUN] would run: systemctl enable --now imagia-restic-backup.timer"
  echo "[DRY-RUN] would run: systemctl enable --now brand-restic-backup.timer"
  echo "[DRY-RUN] would run: systemctl enable --now oss-restic-backup.timer"
  echo "[DRY-RUN] would run: systemctl enable --now restic-prune.timer"
  echo "[DRY-RUN] would run: systemctl enable --now restic-snapshots-metrics.timer"
  echo "[DRY-RUN] would run: systemctl restart prometheus-node-exporter"
  echo "[DRY-RUN] would run: systemctl enable --now memos.service"
  echo "[DRY-RUN] would run: systemctl restart memos.service"
  echo "[DRY-RUN] would run: systemctl enable --now inspiration.service"
  echo "[DRY-RUN] would run: systemctl restart inspiration.service"
  echo "[DRY-RUN] would run: systemctl enable --now mimifit-signed-url-resolver.service"
  echo "[DRY-RUN] would run: systemctl restart mimifit-signed-url-resolver.service"
  echo "[DRY-RUN] would run: systemctl enable --now imagia.service"
  echo "[DRY-RUN] would run: systemctl enable brand.service"
  echo "[DRY-RUN] would run: systemctl restart brand.service"
  echo "[DRY-RUN] would run: systemctl enable oss.service"
  echo "[DRY-RUN] would run: systemctl restart oss.service"
  echo "[DRY-RUN] would install content.service without enabling or starting it"
  echo "[DRY-RUN] would run: systemctl enable --now content-publish.timer"
  echo "[DRY-RUN] would run: systemctl enable dashboard.service"
  echo "[DRY-RUN] would run: systemctl restart dashboard.service"
  if documents_image_is_bootstrap; then
    echo "[DRY-RUN] would install documents.service without enabling or starting it because DOCUMENTS_IMAGE is still bootstrap"
  else
    echo "[DRY-RUN] would run: systemctl enable documents.service"
    echo "[DRY-RUN] would run: systemctl restart documents.service"
  fi
  echo "[DRY-RUN] would run: systemctl enable --now podman-api-large-runner.service"
  echo "[DRY-RUN] would run: systemctl enable --now podman-gitea-large-runner.service"
else
  podman network create --ignore memos_default >/dev/null
  systemctl daemon-reload
  systemctl reload-or-restart systemd-logind.service >/dev/null || systemctl restart systemd-logind.service >/dev/null
  systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target >/dev/null
  systemctl reset-failed sleep.target suspend.target hibernate.target hybrid-sleep.target >/dev/null 2>&1 || true
  systemctl enable --now garage.service >/dev/null || true
  systemctl restart garage.service >/dev/null || true
  if ! podman network exists garage_default; then
    podman network create --ignore garage_default >/dev/null
  fi
  echo "[INFO] Waiting for Garage to be ready..."
  sleep 3
  set -a
  # shellcheck disable=SC1090
  source "${GARAGE_BOOTSTRAP_ENV_STAGE}"
  set +a
  bash /root/apps/garage/garage-bootstrap.sh
  systemctl disable --now memos-backup.timer >/dev/null 2>&1 || true
  systemctl disable --now memos-s3-backup.timer >/dev/null 2>&1 || true
  systemctl disable --now twenty-backup.timer >/dev/null 2>&1 || true
  systemctl reset-failed memos-backup.timer memos-s3-backup.timer twenty-backup.timer >/dev/null 2>&1 || true
  cleanup_unused_zfs_units
  systemctl enable --now memos.service >/dev/null || true
  systemctl restart memos.service >/dev/null || true
  systemctl enable --now twenty.service >/dev/null || true
  systemctl enable --now memos-restic-backup.timer >/dev/null
  systemctl enable --now inspiration-restic-backup.timer >/dev/null
  systemctl enable --now twenty-restic-backup.timer >/dev/null
  systemctl enable --now garage-restic-backup.timer >/dev/null
  systemctl enable --now imagia-restic-backup.timer >/dev/null
  systemctl enable --now brand-restic-backup.timer >/dev/null
  systemctl enable --now oss-restic-backup.timer >/dev/null
  systemctl enable --now restic-prune.timer >/dev/null
  systemctl enable --now restic-snapshots-metrics.timer >/dev/null
  systemctl restart "${NODE_EXPORTER_SERVICE}" >/dev/null
  systemctl enable --now inspiration.service >/dev/null || true
  systemctl restart inspiration.service >/dev/null || true
  systemctl enable --now mimifit-signed-url-resolver.service >/dev/null || true
  systemctl restart mimifit-signed-url-resolver.service >/dev/null || true
  systemctl enable --now imagia.service >/dev/null || true
  systemctl enable brand.service >/dev/null
  systemctl restart brand.service >/dev/null
  systemctl enable oss.service >/dev/null
  systemctl restart oss.service >/dev/null
  systemctl enable --now content-publish.timer >/dev/null
  systemctl enable dashboard.service >/dev/null
  systemctl restart dashboard.service >/dev/null
  if documents_image_is_bootstrap; then
    echo "[INFO] DOCUMENTS_IMAGE is bootstrap; installing files but leaving documents.service disabled/stopped"
    systemctl disable --now documents.service >/dev/null 2>&1 || true
    systemctl reset-failed documents.service >/dev/null 2>&1 || true
  else
    systemctl enable documents.service >/dev/null
    systemctl restart documents.service >/dev/null
  fi
  systemctl enable --now podman-api-large-runner.service >/dev/null
  systemctl enable --now podman-gitea-large-runner.service >/dev/null
fi

if [[ "${DRY_RUN}" -eq 1 ]]; then
  echo "[DRY-RUN] would run: rclone listremotes"
else
  rclone listremotes >/dev/null
fi

echo "[INFO] apply-remote completed (dry_run=${DRY_RUN})"
