#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-apply}"
if [[ "${MODE}" != "apply" && "${MODE}" != "dry-run" ]]; then
  echo "Usage: $0 [apply|dry-run]" >&2
  exit 1
fi

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SECRETS_FILE="${REPO_ROOT}/hosts/poppy/secrets/poppy.yaml"
REMOTE_APPLY="${REPO_ROOT}/hosts/poppy/bootstrap/apply-remote.sh"

# ── App sources ─────────────────────────────────────────────
MEMOS_APP_DIR="${REPO_ROOT}/hosts/poppy/apps/memos"
MEMOS_COMPOSE="${MEMOS_APP_DIR}/compose.yml"
MEMOS_ENV_TPL="${MEMOS_APP_DIR}/.env.template"
MEMOS_RELEASE_ENV="${MEMOS_APP_DIR}/release.conf"
INSPIRATION_APP_DIR="${REPO_ROOT}/hosts/poppy/apps/inspiration"
INSPIRATION_COMPOSE="${INSPIRATION_APP_DIR}/compose.yml"
INSPIRATION_ENV_TPL="${INSPIRATION_APP_DIR}/.env.template"
INSPIRATION_RELEASE_ENV="${INSPIRATION_APP_DIR}/release.conf"
GARAGE_APP_DIR="${REPO_ROOT}/hosts/poppy/apps/garage"
GARAGE_COMPOSE="${GARAGE_APP_DIR}/compose.yml"
GARAGE_CONFIG_TPL="${GARAGE_APP_DIR}/garage-prod.toml.template"
GARAGE_THUMBNAIL_WORKER_CONTAINERFILE="${GARAGE_APP_DIR}/thumbnail-worker/Containerfile"
GARAGE_THUMBNAIL_WORKER="${GARAGE_APP_DIR}/thumbnail-worker/worker.py"
MIMIFIT_RESOLVER_COMPOSE="${REPO_ROOT}/hosts/poppy/apps/mimifit-signed-url-resolver/compose.yml"
MIMIFIT_RESOLVER_CONTAINERFILE="${REPO_ROOT}/hosts/poppy/apps/mimifit-signed-url-resolver/Containerfile"
MIMIFIT_RESOLVER_PACKAGE_JSON="${REPO_ROOT}/hosts/poppy/apps/mimifit-signed-url-resolver/package.json"
MIMIFIT_RESOLVER_SRC="${REPO_ROOT}/hosts/poppy/apps/mimifit-signed-url-resolver/src/index.ts"
MIMIFIT_RESOLVER_ENV_TPL="${REPO_ROOT}/hosts/poppy/apps/mimifit-signed-url-resolver/.env.template"
IMAGIA_APP_DIR="${REPO_ROOT}/hosts/poppy/apps/imagia"
IMAGIA_COMPOSE="${IMAGIA_APP_DIR}/compose.yml"
IMAGIA_ENV_TPL="${IMAGIA_APP_DIR}/.env.template"
IMAGIA_RELEASE_ENV="${IMAGIA_APP_DIR}/release.conf"
BRAND_APP_DIR="${REPO_ROOT}/hosts/poppy/apps/brand"
BRAND_COMPOSE="${BRAND_APP_DIR}/compose.yml"
BRAND_ENV_TPL="${BRAND_APP_DIR}/.env.template"
BRAND_RELEASE_ENV="${BRAND_APP_DIR}/release.conf"
OSS_APP_DIR="${REPO_ROOT}/hosts/poppy/apps/oss"
OSS_COMPOSE="${OSS_APP_DIR}/compose.yml"
OSS_ENV_TPL="${OSS_APP_DIR}/.env.template"
OSS_RELEASE_ENV="${OSS_APP_DIR}/release.conf"
CONTENT_APP_DIR="${REPO_ROOT}/hosts/poppy/apps/content"
CONTENT_COMPOSE="${CONTENT_APP_DIR}/compose.yml"
CONTENT_ENV_TPL="${CONTENT_APP_DIR}/.env.template"
CONTENT_KIWI_CONFIG="${CONTENT_APP_DIR}/kiwi-config.toml"
CONTENT_RELEASE_ENV="${CONTENT_APP_DIR}/release.conf"
DASHBOARD_APP_DIR="${REPO_ROOT}/hosts/poppy/apps/dashboard"
DASHBOARD_COMPOSE="${DASHBOARD_APP_DIR}/compose.yml"
DASHBOARD_ENV_TPL="${DASHBOARD_APP_DIR}/.env.template"
DASHBOARD_RELEASE_ENV="${DASHBOARD_APP_DIR}/release.conf"
DOCUMENTS_APP_DIR="${REPO_ROOT}/hosts/poppy/apps/documents"
DOCUMENTS_COMPOSE="${DOCUMENTS_APP_DIR}/compose.yml"
DOCUMENTS_ENV_TPL="${DOCUMENTS_APP_DIR}/.env.template"
DOCUMENTS_RELEASE_ENV="${DOCUMENTS_APP_DIR}/release.conf"
CONTENT_PUBLISH_ENV_TPL="${CONTENT_APP_DIR}/publish.env.template"
CONTENT_PUBLISH_SCRIPT="${REPO_ROOT}/hosts/poppy/scripts/content-pull-publish.sh"
CONTENT_PUBLISH_STATUS_SCRIPT="${REPO_ROOT}/hosts/poppy/scripts/content-publish-status.sh"
CONTENT_TRIGGER_PUBLISH_SCRIPT="${REPO_ROOT}/hosts/poppy/scripts/content-trigger-publish.sh"
ASTER_TASK_SCRIPT="${REPO_ROOT}/hosts/aster/scripts/pi-task-run.sh"

# ── Host infrastructure runners ───────────────────────────
GITEA_LARGE_RUNNER_DIR="${REPO_ROOT}/hosts/poppy/runners/gitea-large-runner"
GITEA_LARGE_RUNNER_CONFIG="${GITEA_LARGE_RUNNER_DIR}/config.yaml.template"
GITEA_LARGE_RUNNER_ENV_TPL="${GITEA_LARGE_RUNNER_DIR}/runner.env.template"
GITEA_LARGE_RUNNER_PREPARE="${GITEA_LARGE_RUNNER_DIR}/prepare-podman-api.sh"
GITEA_LARGE_RUNNER_BUILDKIT_CHECK="${GITEA_LARGE_RUNNER_DIR}/check-buildkit-resource-limits.sh"
GITEA_LARGE_RUNNER_PODMAN_API_SVC="${GITEA_LARGE_RUNNER_DIR}/podman-api-large-runner.service"
GITEA_LARGE_RUNNER_SVC="${GITEA_LARGE_RUNNER_DIR}/podman-gitea-large-runner.service"

# ── Script backups ─────────────────────────────────────────
MEMOS_BACKUP="${REPO_ROOT}/hosts/poppy/scripts/memos-backup.sh"
MEMOS_UPLOAD="${REPO_ROOT}/hosts/poppy/scripts/memos-upload-backups.sh"

# ── Systemd backup ─────────────────────────────────────────
MEMOS_BACKUP_SVC="${REPO_ROOT}/hosts/poppy/systemd/memos-backup.service"
MEMOS_BACKUP_TMR="${REPO_ROOT}/hosts/poppy/systemd/memos-backup.timer"
MEMOS_S3_BACKUP_SVC="${REPO_ROOT}/hosts/poppy/systemd/memos-s3-backup.service"
MEMOS_S3_BACKUP_TMR="${REPO_ROOT}/hosts/poppy/systemd/memos-s3-backup.timer"

# ── Systemd app units ──────────────────────────────────────
MEMOS_SVC="${REPO_ROOT}/hosts/poppy/systemd/memos.service"
INSPIRATION_SVC="${REPO_ROOT}/hosts/poppy/systemd/inspiration.service"
GARAGE_SVC="${REPO_ROOT}/hosts/poppy/systemd/garage.service"
MIMIFIT_RESOLVER_SVC="${REPO_ROOT}/hosts/poppy/systemd/mimifit-signed-url-resolver.service"
IMAGIA_SVC="${REPO_ROOT}/hosts/poppy/systemd/imagia.service"
BRAND_SVC="${REPO_ROOT}/hosts/poppy/systemd/brand.service"
OSS_SVC="${REPO_ROOT}/hosts/poppy/systemd/oss.service"
CONTENT_SVC="${REPO_ROOT}/hosts/poppy/systemd/content.service"
CONTENT_PUBLISH_SVC="${REPO_ROOT}/hosts/poppy/systemd/content-publish.service"
CONTENT_PUBLISH_TMR="${REPO_ROOT}/hosts/poppy/systemd/content-publish.timer"
DASHBOARD_SVC="${REPO_ROOT}/hosts/poppy/systemd/dashboard.service"
DOCUMENTS_SVC="${REPO_ROOT}/hosts/poppy/systemd/documents.service"
LOGIND_NO_SUSPEND_CONF="${REPO_ROOT}/hosts/poppy/systemd/logind.conf.d/10-server-no-suspend.conf"

# ── Twenty ─────────────────────────────────────────────────
TWENTY_COMPOSE="${REPO_ROOT}/hosts/poppy/apps/twenty/compose.yml"
TWENTY_ENV_TPL="${REPO_ROOT}/hosts/poppy/apps/twenty/.env.template"
TWENTY_SVC="${REPO_ROOT}/hosts/poppy/systemd/twenty.service"

# ── Twenty backup ─────────────────────────────────────────
TWENTY_BACKUP="${REPO_ROOT}/hosts/poppy/scripts/twenty-backup.sh"
TWENTY_BACKUP_SVC="${REPO_ROOT}/hosts/poppy/systemd/twenty-backup.service"
TWENTY_BACKUP_TMR="${REPO_ROOT}/hosts/poppy/systemd/twenty-backup.timer"

# ── Restic ─────────────────────────────────────────────────
RESTIC_ENV_TPL="${REPO_ROOT}/hosts/poppy/.env.restic.template"
RESTIC_INIT="${REPO_ROOT}/hosts/poppy/scripts/restic/restic-init.sh"
RESTIC_PRUNE="${REPO_ROOT}/hosts/poppy/scripts/restic/restic-prune.sh"
RESTIC_PRUNE_SVC="${REPO_ROOT}/hosts/poppy/systemd/restic-prune.service"
RESTIC_PRUNE_TMR="${REPO_ROOT}/hosts/poppy/systemd/restic-prune.timer"
RESTIC_RESTORE="${REPO_ROOT}/hosts/poppy/scripts/restic/restic-restore.sh"
RESTIC_RESTORE_STACK="${REPO_ROOT}/hosts/poppy/scripts/restic/restic-restore-stack.sh"
RESTIC_MEMOS_BACKUP="${REPO_ROOT}/hosts/poppy/scripts/restic/memos-restic-backup.sh"
RESTIC_INSPIRATION_BACKUP="${REPO_ROOT}/hosts/poppy/scripts/restic/inspiration-restic-backup.sh"
RESTIC_TWENTY_BACKUP="${REPO_ROOT}/hosts/poppy/scripts/restic/twenty-restic-backup.sh"
RESTIC_GARAGE_BACKUP="${REPO_ROOT}/hosts/poppy/scripts/restic/garage-restic-backup.sh"
RESTIC_IMAGIA_BACKUP="${REPO_ROOT}/hosts/poppy/scripts/restic/imagia-restic-backup.sh"
RESTIC_BRAND_BACKUP="${REPO_ROOT}/hosts/poppy/scripts/restic/brand-restic-backup.sh"
RESTIC_OSS_BACKUP="${REPO_ROOT}/hosts/poppy/scripts/restic/oss-restic-backup.sh"
RESTIC_DASHBOARD_BACKUP="${REPO_ROOT}/hosts/poppy/scripts/restic/dashboard-restic-backup.sh"
RESTIC_SMOKE_ALL="${REPO_ROOT}/hosts/poppy/scripts/restic/restic-smoke-restore-all.sh"
RESTIC_SNAPSHOTS_METRICS="${REPO_ROOT}/hosts/poppy/scripts/restic/restic-snapshots-metrics.sh"
RESTIC_SNAPSHOTS_METRICS_SVC="${REPO_ROOT}/hosts/poppy/systemd/restic-snapshots-metrics.service"
RESTIC_SNAPSHOTS_METRICS_TMR="${REPO_ROOT}/hosts/poppy/systemd/restic-snapshots-metrics.timer"
NODE_EXPORTER_DEFAULT="${REPO_ROOT}/hosts/poppy/config/prometheus-node-exporter.default"
MEMOS_RESTIC_BACKUP_SVC="${REPO_ROOT}/hosts/poppy/systemd/memos-restic-backup.service"
MEMOS_RESTIC_BACKUP_TMR="${REPO_ROOT}/hosts/poppy/systemd/memos-restic-backup.timer"
INSPIRATION_RESTIC_BACKUP_SVC="${REPO_ROOT}/hosts/poppy/systemd/inspiration-restic-backup.service"
INSPIRATION_RESTIC_BACKUP_TMR="${REPO_ROOT}/hosts/poppy/systemd/inspiration-restic-backup.timer"
TWENTY_RESTIC_BACKUP_SVC="${REPO_ROOT}/hosts/poppy/systemd/twenty-restic-backup.service"
TWENTY_RESTIC_BACKUP_TMR="${REPO_ROOT}/hosts/poppy/systemd/twenty-restic-backup.timer"
GARAGE_RESTIC_BACKUP_SVC="${REPO_ROOT}/hosts/poppy/systemd/garage-restic-backup.service"
GARAGE_RESTIC_BACKUP_TMR="${REPO_ROOT}/hosts/poppy/systemd/garage-restic-backup.timer"
IMAGIA_RESTIC_BACKUP_SVC="${REPO_ROOT}/hosts/poppy/systemd/imagia-restic-backup.service"
IMAGIA_RESTIC_BACKUP_TMR="${REPO_ROOT}/hosts/poppy/systemd/imagia-restic-backup.timer"
BRAND_RESTIC_BACKUP_SVC="${REPO_ROOT}/hosts/poppy/systemd/brand-restic-backup.service"
BRAND_RESTIC_BACKUP_TMR="${REPO_ROOT}/hosts/poppy/systemd/brand-restic-backup.timer"
OSS_RESTIC_BACKUP_SVC="${REPO_ROOT}/hosts/poppy/systemd/oss-restic-backup.service"
OSS_RESTIC_BACKUP_TMR="${REPO_ROOT}/hosts/poppy/systemd/oss-restic-backup.timer"
DASHBOARD_RESTIC_BACKUP_SVC="${REPO_ROOT}/hosts/poppy/systemd/dashboard-restic-backup.service"
DASHBOARD_RESTIC_BACKUP_TMR="${REPO_ROOT}/hosts/poppy/systemd/dashboard-restic-backup.timer"
JUSTFILE_POPPYP="${REPO_ROOT}/hosts/poppy/justfile"

# ── Garage bootstrap ──────────────────────────────────────
GARAGE_BOOTSTRAP="${REPO_ROOT}/hosts/poppy/scripts/garage-bootstrap.sh"
GARAGE_THUMBNAIL_BACKFILL="${REPO_ROOT}/hosts/poppy/scripts/garage-thumbnail-backfill.sh"
MEMOS_S3_BACKUP="${REPO_ROOT}/hosts/poppy/scripts/memos-backup-s3.sh"
MEMOS_STORAGE_INIT="${REPO_ROOT}/hosts/poppy/scripts/memos-storage-init.sh"
MEMOS_STORAGE_MIGRATE="${REPO_ROOT}/hosts/poppy/scripts/memos-storage-migrate.sh"
MEMOS_ENV_S3_TPL="${REPO_ROOT}/hosts/poppy/apps/memos/.env.template.s3"

for cmd in sops yq ssh scp python3; do
  command -v "${cmd}" >/dev/null 2>&1 || { echo "[ERROR] missing command: ${cmd}" >&2; exit 1; }
done

AGENTS_MD="${REPO_ROOT}/hosts/poppy/AGENTS.md"

for f in \
  "${SECRETS_FILE}" "${REMOTE_APPLY}" \
  "${MEMOS_COMPOSE}" "${MEMOS_ENV_TPL}" "${MEMOS_RELEASE_ENV}" \
  \
  "${INSPIRATION_COMPOSE}" "${INSPIRATION_ENV_TPL}" "${INSPIRATION_RELEASE_ENV}" \
  "${GARAGE_COMPOSE}" "${GARAGE_CONFIG_TPL}" "${GARAGE_THUMBNAIL_WORKER_CONTAINERFILE}" "${GARAGE_THUMBNAIL_WORKER}" \
  "${MIMIFIT_RESOLVER_COMPOSE}" "${MIMIFIT_RESOLVER_CONTAINERFILE}" "${MIMIFIT_RESOLVER_PACKAGE_JSON}" "${MIMIFIT_RESOLVER_SRC}" "${MIMIFIT_RESOLVER_ENV_TPL}" \
  "${IMAGIA_COMPOSE}" "${IMAGIA_ENV_TPL}" "${IMAGIA_RELEASE_ENV}" \
  "${BRAND_COMPOSE}" "${BRAND_ENV_TPL}" "${BRAND_RELEASE_ENV}" \
  "${OSS_COMPOSE}" "${OSS_ENV_TPL}" "${OSS_RELEASE_ENV}" "${CONTENT_COMPOSE}" "${CONTENT_ENV_TPL}" "${CONTENT_KIWI_CONFIG}" "${CONTENT_RELEASE_ENV}" "${DASHBOARD_COMPOSE}" "${DASHBOARD_ENV_TPL}" "${DASHBOARD_RELEASE_ENV}" "${DOCUMENTS_COMPOSE}" "${DOCUMENTS_ENV_TPL}" "${DOCUMENTS_RELEASE_ENV}" "${CONTENT_PUBLISH_ENV_TPL}" "${CONTENT_PUBLISH_SCRIPT}" "${CONTENT_PUBLISH_STATUS_SCRIPT}" "${CONTENT_TRIGGER_PUBLISH_SCRIPT}" "${ASTER_TASK_SCRIPT}" \
  "${GITEA_LARGE_RUNNER_CONFIG}" "${GITEA_LARGE_RUNNER_ENV_TPL}" "${GITEA_LARGE_RUNNER_PREPARE}" "${GITEA_LARGE_RUNNER_BUILDKIT_CHECK}" "${GITEA_LARGE_RUNNER_PODMAN_API_SVC}" "${GITEA_LARGE_RUNNER_SVC}" \
  "${MEMOS_BACKUP}" "${MEMOS_UPLOAD}" "${MEMOS_S3_BACKUP}" "${MEMOS_STORAGE_INIT}" "${MEMOS_STORAGE_MIGRATE}" \
  \
  "${MEMOS_BACKUP_SVC}" "${MEMOS_BACKUP_TMR}" \
  "${MEMOS_S3_BACKUP_SVC}" "${MEMOS_S3_BACKUP_TMR}" \
  "${MEMOS_SVC}" "${INSPIRATION_SVC}" "${GARAGE_SVC}" "${MIMIFIT_RESOLVER_SVC}" "${IMAGIA_SVC}" "${BRAND_SVC}" "${OSS_SVC}" "${CONTENT_SVC}" "${CONTENT_PUBLISH_SVC}" "${CONTENT_PUBLISH_TMR}" "${DASHBOARD_SVC}" "${DOCUMENTS_SVC}" "${GARAGE_BOOTSTRAP}" "${GARAGE_THUMBNAIL_BACKFILL}" \
  "${TWENTY_COMPOSE}" "${TWENTY_ENV_TPL}" "${TWENTY_SVC}" \
  "${TWENTY_BACKUP}" "${TWENTY_BACKUP_SVC}" "${TWENTY_BACKUP_TMR}" \
  "${RESTIC_ENV_TPL}" "${RESTIC_INIT}" \
  "${RESTIC_PRUNE}" "${RESTIC_PRUNE_SVC}" "${RESTIC_PRUNE_TMR}" \
  "${RESTIC_RESTORE}" "${RESTIC_RESTORE_STACK}" "${RESTIC_MEMOS_BACKUP}" "${RESTIC_INSPIRATION_BACKUP}" "${RESTIC_TWENTY_BACKUP}" "${RESTIC_GARAGE_BACKUP}" "${RESTIC_IMAGIA_BACKUP}" "${RESTIC_BRAND_BACKUP}" "${RESTIC_OSS_BACKUP}" "${RESTIC_DASHBOARD_BACKUP}" "${RESTIC_SMOKE_ALL}" "${RESTIC_SNAPSHOTS_METRICS}" "${RESTIC_SNAPSHOTS_METRICS_SVC}" "${RESTIC_SNAPSHOTS_METRICS_TMR}" "${NODE_EXPORTER_DEFAULT}" \
  "${MEMOS_RESTIC_BACKUP_SVC}" "${MEMOS_RESTIC_BACKUP_TMR}" \
  "${INSPIRATION_RESTIC_BACKUP_SVC}" "${INSPIRATION_RESTIC_BACKUP_TMR}" "${TWENTY_RESTIC_BACKUP_SVC}" "${TWENTY_RESTIC_BACKUP_TMR}" "${GARAGE_RESTIC_BACKUP_SVC}" "${GARAGE_RESTIC_BACKUP_TMR}" "${IMAGIA_RESTIC_BACKUP_SVC}" "${IMAGIA_RESTIC_BACKUP_TMR}" "${BRAND_RESTIC_BACKUP_SVC}" "${BRAND_RESTIC_BACKUP_TMR}" "${OSS_RESTIC_BACKUP_SVC}" "${OSS_RESTIC_BACKUP_TMR}" "${DASHBOARD_RESTIC_BACKUP_SVC}" "${DASHBOARD_RESTIC_BACKUP_TMR}" "${JUSTFILE_POPPYP}" \
  "${MEMOS_ENV_S3_TPL}" "${AGENTS_MD}"; do
  [[ -f "${f}" ]] || { echo "[ERROR] missing file ${f}" >&2; exit 1; }
done

umask 077
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

DECRYPTED="${TMP_DIR}/poppy.dec.yaml"
RCLONE_CONF="${TMP_DIR}/rclone.conf"
SYNC_SCRIPT="${TMP_DIR}/sync-capsule.sh"
CRON_LINE_FILE="${TMP_DIR}/cron-line.txt"
INSPIRATION_ENV="${TMP_DIR}/inspiration.env"
GARAGE_CONFIG="${TMP_DIR}/garage-prod.toml"
MIMIFIT_RESOLVER_ENV="${TMP_DIR}/mimifit-signed-url-resolver.env"
IMAGIA_ENV="${TMP_DIR}/imagia.env"
BRAND_ENV="${TMP_DIR}/brand.env"
OSS_ENV="${TMP_DIR}/oss.env"
GARAGE_BOOTSTRAP_ENV="${TMP_DIR}/garage-bootstrap.env"
GARAGE_THUMBNAIL_WORKER_ENV="${TMP_DIR}/garage-thumbnail-worker.env"
MEMOS_ENV="${TMP_DIR}/memos.env"
GITEA_LARGE_RUNNER_ENV="${TMP_DIR}/gitea-large-runner.env"
DASHBOARD_ENV="${TMP_DIR}/dashboard.env"
DOCUMENTS_ENV="${TMP_DIR}/documents.env"

sops -d "${SECRETS_FILE}" > "${DECRYPTED}"

# ── Config de base ───────────────────────────────────────
SSH_HOST="$(yq -r '.poppy.ssh_host' "${DECRYPTED}")"
CLIENT_ID="$(yq -r '.rclone.gdrive.client_id' "${DECRYPTED}")"
CLIENT_SECRET="$(yq -r '.rclone.gdrive.client_secret' "${DECRYPTED}")"
GDRIVE_TOKEN="$(yq -r '.rclone.gdrive.token_json' "${DECRYPTED}")"
CAPSULE_TOKEN="$(yq -r '.rclone.gdrive_capsule.token_json' "${DECRYPTED}")"
ROOT_FOLDER_ID="$(yq -r '.rclone.gdrive_capsule.root_folder_id' "${DECRYPTED}")"
DEST_SUBPATH="$(yq -r '.sync.destination_subpath' "${DECRYPTED}")"
SCHEDULE_CRON="$(yq -r '.sync.schedule_cron' "${DECRYPTED}")"

# ── Secrets apps ─────────────────────────────────────────
# Inspiration app secrets
GARAGE_BUCKET="$(yq -r '.apps.inspiration.garage_bucket' "${DECRYPTED}")"
GARAGE_ACCESS_KEY_ID="$(yq -r '.apps.inspiration.garage_access_key_id' "${DECRYPTED}")"
GARAGE_SECRET_ACCESS_KEY="$(yq -r '.apps.inspiration.garage_secret_access_key' "${DECRYPTED}")"
GEMINI_API_KEY="$(yq -r '.apps.inspiration.gemini_api_key // ""' "${DECRYPTED}")"
GARAGE_RPC_SECRET="$(yq -r '.apps.garage.rpc_secret' "${DECRYPTED}")"
GARAGE_ADMIN_TOKEN="$(yq -r '.apps.garage.admin_token' "${DECRYPTED}")"
GARAGE_METRICS_TOKEN="$(yq -r '.apps.garage.metrics_token' "${DECRYPTED}")"
GARAGE_THUMBNAIL_WORKER_ACCESS_KEY_ID="$(yq -r '.apps.garage.thumbnail_worker_access_key_id' "${DECRYPTED}")"
GARAGE_THUMBNAIL_WORKER_SECRET_ACCESS_KEY="$(yq -r '.apps.garage.thumbnail_worker_secret_access_key' "${DECRYPTED}")"
MEMOS_GARAGE_ACCESS_KEY_ID="$(yq -r '.apps.memos.garage_access_key_id' "${DECRYPTED}")"
MEMOS_GARAGE_SECRET_ACCESS_KEY="$(yq -r '.apps.memos.garage_secret_access_key' "${DECRYPTED}")"
MIMIFIT_GARAGE_ACCESS_KEY_ID="$(yq -r '.apps.mimifit.garage_access_key_id // .apps.memos.garage_access_key_id' "${DECRYPTED}")"
MIMIFIT_GARAGE_SECRET_ACCESS_KEY="$(yq -r '.apps.mimifit.garage_secret_access_key // .apps.memos.garage_secret_access_key' "${DECRYPTED}")"
MIMIFIT_RESOLVER_BEARER_TOKEN="$(yq -r '.apps.mimifit.resolver_bearer_token // .apps.garage.admin_token' "${DECRYPTED}")"
IMAGIA_GARAGE_ACCESS_KEY_ID="$(yq -r '.apps.imagia.garage_access_key_id' "${DECRYPTED}")"
IMAGIA_GARAGE_SECRET_ACCESS_KEY="$(yq -r '.apps.imagia.garage_secret_access_key' "${DECRYPTED}")"
BRAND_STORAGE_BUCKET="$(yq -r '.apps.brand.garage_bucket' "${DECRYPTED}")"
BRAND_STORAGE_ACCESS_KEY_ID="$(yq -r '.apps.brand.garage_access_key_id' "${DECRYPTED}")"
BRAND_STORAGE_SECRET_ACCESS_KEY="$(yq -r '.apps.brand.garage_secret_access_key' "${DECRYPTED}")"
J12Z_ASSETS_GARAGE_BUCKET="$(yq -r '.apps.j12z_assets.garage_bucket' "${DECRYPTED}")"
J12Z_ASSETS_GARAGE_ACCESS_KEY_ID="$(yq -r '.apps.j12z_assets.garage_access_key_id' "${DECRYPTED}")"
J12Z_ASSETS_GARAGE_SECRET_ACCESS_KEY="$(yq -r '.apps.j12z_assets.garage_secret_access_key' "${DECRYPTED}")"
if [[ "${J12Z_ASSETS_GARAGE_BUCKET}" != "j12z-assets" ]]; then
  echo "[ERROR] apps.j12z_assets.garage_bucket must be j12z-assets, got: ${J12Z_ASSETS_GARAGE_BUCKET}" >&2
  exit 1
fi
BRAND_POCKETBASE_SUPERUSER_EMAIL="$(yq -r '.apps.brand.pocketbase_superuser_email' "${DECRYPTED}")"
BRAND_POCKETBASE_SUPERUSER_PASSWORD="$(yq -r '.apps.brand.pocketbase_superuser_password' "${DECRYPTED}")"
OSS_POCKETBASE_SUPERUSER_EMAIL="$(yq -r '.apps.oss.pocketbase_superuser_email' "${DECRYPTED}")"
OSS_POCKETBASE_SUPERUSER_PASSWORD="$(yq -r '.apps.oss.pocketbase_superuser_password' "${DECRYPTED}")"
DASHBOARD_SECRET_ENCRYPTION_KEY="$(yq -r '.apps.dashboard.secret_encryption_key // ""' "${DECRYPTED}")"

# Twenty secrets
TWENTY_PG_PASSWORD="$(yq -r '.apps.twenty.pg_database_password' "${DECRYPTED}")"
TWENTY_APP_SECRET="$(yq -r '.apps.twenty.app_secret' "${DECRYPTED}")"
TWENTY_GOOGLE_CLIENT_ID="$(yq -r '.apps.twenty.google_client_id' "${DECRYPTED}")"
TWENTY_GOOGLE_CLIENT_SECRET="$(yq -r '.apps.twenty.google_client_secret' "${DECRYPTED}")"
TWENTY_SERVER_URL="$(yq -r '.apps.twenty.server_url' "${DECRYPTED}")"
TWENTY_STORAGE_ACCESS_KEY_ID="$(yq -r '.apps.twenty.storage_access_key_id' "${DECRYPTED}")"
TWENTY_STORAGE_SECRET_ACCESS_KEY="$(yq -r '.apps.twenty.storage_secret_access_key' "${DECRYPTED}")"

RESTIC_PASSWORD="$(yq -r '.apps.restic.password' "${DECRYPTED}")"
GITEA_LARGE_RUNNER_REGISTRATION_TOKEN="$(yq -r '.runners.gitea_large_runner.registration_token // ""' "${DECRYPTED}")"

# Non-secret immutable release refs (tag + digest)
# shellcheck disable=SC1090
source "${MEMOS_RELEASE_ENV}"
# shellcheck disable=SC1090
source "${INSPIRATION_RELEASE_ENV}"
# shellcheck disable=SC1090
source "${IMAGIA_RELEASE_ENV}"
# shellcheck disable=SC1090
source "${BRAND_RELEASE_ENV}"
# shellcheck disable=SC1090
source "${OSS_RELEASE_ENV}"
# shellcheck disable=SC1090
source "${CONTENT_RELEASE_ENV}"
# shellcheck disable=SC1090
source "${DASHBOARD_RELEASE_ENV}"
# shellcheck disable=SC1090
source "${DOCUMENTS_RELEASE_ENV}"
: "${MEMOS_IMAGE:?Missing MEMOS_IMAGE in ${MEMOS_RELEASE_ENV}}"
: "${INSPIRATION_IMAGE:?Missing INSPIRATION_IMAGE in ${INSPIRATION_RELEASE_ENV}}"
: "${IMAGIA_IMAGE:?Missing IMAGIA_IMAGE in ${IMAGIA_RELEASE_ENV}}"
: "${BRAND_IMAGE:?Missing BRAND_IMAGE in ${BRAND_RELEASE_ENV}}"
: "${OSS_IMAGE:?Missing OSS_IMAGE in ${OSS_RELEASE_ENV}}"
: "${CONTENT_IMAGE:?Missing CONTENT_IMAGE in ${CONTENT_RELEASE_ENV}}"
: "${DASHBOARD_IMAGE:?Missing DASHBOARD_IMAGE in ${DASHBOARD_RELEASE_ENV}}"
: "${DOCUMENTS_IMAGE:?Missing DOCUMENTS_IMAGE in ${DOCUMENTS_RELEASE_ENV}}"

for v in SSH_HOST CLIENT_ID CLIENT_SECRET GDRIVE_TOKEN CAPSULE_TOKEN ROOT_FOLDER_ID DEST_SUBPATH SCHEDULE_CRON GARAGE_THUMBNAIL_WORKER_ACCESS_KEY_ID GARAGE_THUMBNAIL_WORKER_SECRET_ACCESS_KEY MEMOS_GARAGE_ACCESS_KEY_ID MEMOS_GARAGE_SECRET_ACCESS_KEY MIMIFIT_GARAGE_ACCESS_KEY_ID MIMIFIT_GARAGE_SECRET_ACCESS_KEY MIMIFIT_RESOLVER_BEARER_TOKEN IMAGIA_GARAGE_ACCESS_KEY_ID IMAGIA_GARAGE_SECRET_ACCESS_KEY BRAND_STORAGE_BUCKET BRAND_STORAGE_ACCESS_KEY_ID BRAND_STORAGE_SECRET_ACCESS_KEY J12Z_ASSETS_GARAGE_BUCKET J12Z_ASSETS_GARAGE_ACCESS_KEY_ID J12Z_ASSETS_GARAGE_SECRET_ACCESS_KEY BRAND_POCKETBASE_SUPERUSER_EMAIL BRAND_POCKETBASE_SUPERUSER_PASSWORD OSS_POCKETBASE_SUPERUSER_EMAIL OSS_POCKETBASE_SUPERUSER_PASSWORD TWENTY_PG_PASSWORD TWENTY_APP_SECRET TWENTY_GOOGLE_CLIENT_ID TWENTY_GOOGLE_CLIENT_SECRET TWENTY_STORAGE_ACCESS_KEY_ID TWENTY_STORAGE_SECRET_ACCESS_KEY RESTIC_PASSWORD GITEA_LARGE_RUNNER_REGISTRATION_TOKEN DASHBOARD_SECRET_ENCRYPTION_KEY; do
  val="${!v}"
  [[ -n "${val}" && "${val}" != "null" ]] || { echo "[ERROR] missing value: ${v}" >&2; exit 1; }
done

# ── Génère rclone.conf ───────────────────────────────────
python3 - "${RCLONE_CONF}" "${CLIENT_ID}" "${CLIENT_SECRET}" "${GDRIVE_TOKEN}" "${CAPSULE_TOKEN}" "${ROOT_FOLDER_ID}" <<'PY'
import configparser, sys
from pathlib import Path
out = Path(sys.argv[1])
client_id, client_secret, gdrive_token, capsule_token, root_folder_id = sys.argv[2:]
cp = configparser.RawConfigParser()
cp["gdrive"] = {
    "type": "drive", "client_id": client_id, "client_secret": client_secret,
    "scope": "drive", "token": gdrive_token, "team_drive": "",
}
cp["gdrive_capsule"] = {
    "type": "drive", "scope": "drive", "token": capsule_token,
    "team_drive": "", "root_folder_id": root_folder_id,
}
with out.open("w") as f:
    cp.write(f)
PY

# ── Génère sync-capsule.sh ────────────────────────────────
cat > "${SYNC_SCRIPT}" <<EOF
#!/bin/bash
set -euo pipefail

DEST_SUBPATH="\${DEST_SUBPATH:-${DEST_SUBPATH}}"
SYNC_TIMEOUT="\${SYNC_TIMEOUT:-18h}"
LOCK_FILE="\${SYNC_LOCK_FILE:-/run/poppy-sync-capsule.lock}"
LOG_FILE="\${SYNC_LOG_FILE:-/var/log/rclone-sync.log}"
DEST="gdrive_capsule:\${DEST_SUBPATH}"

exec 9>"\${LOCK_FILE}"
if ! flock -n 9; then
  echo "[\$(date)] [ERROR] Synchro deja en cours (\${LOCK_FILE}); skip pour eviter un overlap."
  exit 75
fi

echo "[\$(date)] Demarrage de la synchro vers Google Drive (folderID -> \${DEST_SUBPATH}/, timeout=\${SYNC_TIMEOUT})..."

if timeout --kill-after=15m "\${SYNC_TIMEOUT}" \\
  rclone sync /backup-disk "\${DEST}" \\
    --transfers=2 \\
    --checkers=4 \\
    --fast-list \\
    --stats=5m \\
    --stats-one-line \\
    --log-level INFO \\
    --log-file "\${LOG_FILE}"; then
  echo "[\$(date)] Synchro terminee."
else
  rc="\$?"
  echo "[\$(date)] [ERROR] Synchro echouee ou interrompue (rc=\${rc}, timeout=\${SYNC_TIMEOUT})."
  exit "\${rc}"
fi
EOF
chmod 700 "${SYNC_SCRIPT}"

printf "%s /root/sync-capsule.sh > /var/log/rclone-sync.log 2>&1\n" "${SCHEDULE_CRON}" > "${CRON_LINE_FILE}"

# ── Génère .env depuis templates ──────────────────────────
python3 - "${MEMOS_ENV_TPL}" "${MEMOS_IMAGE}" > "${MEMOS_ENV}" <<'PYMEMOSENV'
import sys
template = open(sys.argv[1]).read()
print(template.replace("{{MEMOS_IMAGE}}", sys.argv[2]))
PYMEMOSENV

python3 - "${INSPIRATION_ENV_TPL}" "${GARAGE_BUCKET}" "${GARAGE_ACCESS_KEY_ID}" "${GARAGE_SECRET_ACCESS_KEY}" "${GEMINI_API_KEY}" "${INSPIRATION_IMAGE}" > "${INSPIRATION_ENV}" <<'PYINSP'
import sys
from pathlib import Path
template = Path(sys.argv[1]).read_text()
bucket, key_id, secret_key, gemini, image_ref = sys.argv[2:]
result = template.replace("{{GARAGE_BUCKET}}", bucket)
result = result.replace("{{GARAGE_ACCESS_KEY_ID}}", key_id)
result = result.replace("{{GARAGE_SECRET_ACCESS_KEY}}", secret_key)
result = result.replace("{{GEMINI_API_KEY}}", gemini)
result = result.replace("{{INSPIRATION_IMAGE}}", image_ref)
print(result)
PYINSP

# ── Génère .env.s3 pour memos ───────────────────────────
python3 - "${MEMOS_ENV_S3_TPL}" "${MEMOS_GARAGE_ACCESS_KEY_ID}" "${MEMOS_GARAGE_SECRET_ACCESS_KEY}" > "${TMP_DIR}/memos.env.s3" <<'PY3B'
import sys
template = open(sys.argv[1]).read()
key_id = sys.argv[2]
secret = sys.argv[3]
print(template.replace("{{MEMOS_GARAGE_ACCESS_KEY_ID}}", key_id)
     .replace("{{MEMOS_GARAGE_SECRET_ACCESS_KEY}}", secret))
PY3B

# ── Génère restic.env ────────────────────────────────
python3 - "${RESTIC_ENV_TPL}" "${RESTIC_PASSWORD}" > "${TMP_DIR}/restic.env" <<'PYRESTIC'
import sys
print(open(sys.argv[1]).read().replace("{{RESTIC_PASSWORD}}", sys.argv[2]))
PYRESTIC

# ── Génère .env pour twenty ─────────────────────────────
python3 - "${TWENTY_ENV_TPL}" "${TWENTY_PG_PASSWORD}" "${TWENTY_APP_SECRET}" \
  "${TWENTY_GOOGLE_CLIENT_ID}" "${TWENTY_GOOGLE_CLIENT_SECRET}" "${TWENTY_SERVER_URL}" \
  "${TWENTY_STORAGE_ACCESS_KEY_ID}" "${TWENTY_STORAGE_SECRET_ACCESS_KEY}" > "${TMP_DIR}/twenty.env" <<'PYTW'
import sys
template = open(sys.argv[1]).read()
print(template
    .replace("{{PG_DATABASE_PASSWORD}}", sys.argv[2])
    .replace("{{APP_SECRET}}", sys.argv[3])
    .replace("{{GOOGLE_CLIENT_ID}}", sys.argv[4])
    .replace("{{GOOGLE_CLIENT_SECRET}}", sys.argv[5])
    .replace("{{SERVER_URL}}", sys.argv[6])
    .replace("{{STORAGE_ACCESS_KEY_ID}}", sys.argv[7])
    .replace("{{STORAGE_SECRET_ACCESS_KEY}}", sys.argv[8]))
PYTW

# ── Génère garage-prod.toml depuis template ───────────────
python3 - "${GARAGE_CONFIG_TPL}" "${GARAGE_RPC_SECRET}" "${GARAGE_ADMIN_TOKEN}" "${GARAGE_METRICS_TOKEN}" > "${GARAGE_CONFIG}" <<'PY4'
import sys
template = open(sys.argv[1]).read()
rpc, admin, metrics = sys.argv[2:]
result = template.replace("{{RPC_SECRET}}", rpc)
result = result.replace("{{ADMIN_TOKEN}}", admin)
result = result.replace("{{METRICS_TOKEN}}", metrics)
print(result)
PY4

python3 - "${MIMIFIT_RESOLVER_ENV_TPL}" "${MIMIFIT_GARAGE_ACCESS_KEY_ID}" "${MIMIFIT_GARAGE_SECRET_ACCESS_KEY}" "${MIMIFIT_RESOLVER_BEARER_TOKEN}" > "${MIMIFIT_RESOLVER_ENV}" <<'PYLIB'
import sys
template = open(sys.argv[1]).read()
print(template
    .replace("{{MIMIFIT_GARAGE_ACCESS_KEY_ID}}", sys.argv[2])
    .replace("{{MIMIFIT_GARAGE_SECRET_ACCESS_KEY}}", sys.argv[3])
    .replace("{{MIMIFIT_RESOLVER_BEARER_TOKEN}}", sys.argv[4]))
PYLIB

python3 - "${IMAGIA_ENV_TPL}" "${IMAGIA_GARAGE_ACCESS_KEY_ID}" "${IMAGIA_GARAGE_SECRET_ACCESS_KEY}" "${IMAGIA_IMAGE}" > "${IMAGIA_ENV}" <<'PYIMAGIA'
import sys
template = open(sys.argv[1]).read()
print(template
    .replace("{{IMAGIA_GARAGE_ACCESS_KEY_ID}}", sys.argv[2])
    .replace("{{IMAGIA_GARAGE_SECRET_ACCESS_KEY}}", sys.argv[3])
    .replace("{{IMAGIA_IMAGE}}", sys.argv[4]))
PYIMAGIA

python3 - "${BRAND_ENV_TPL}" "${BRAND_STORAGE_BUCKET}" "${BRAND_STORAGE_ACCESS_KEY_ID}" "${BRAND_STORAGE_SECRET_ACCESS_KEY}" "${BRAND_POCKETBASE_SUPERUSER_EMAIL}" "${BRAND_POCKETBASE_SUPERUSER_PASSWORD}" "${BRAND_IMAGE}" > "${BRAND_ENV}" <<'PYBRAND'
import sys
template = open(sys.argv[1]).read()
bucket, key_id, secret_key, pb_email, pb_password, image_ref = sys.argv[2:]
print(template
    .replace("{{BRAND_STORAGE_BUCKET}}", bucket)
    .replace("{{BRAND_STORAGE_ACCESS_KEY_ID}}", key_id)
    .replace("{{BRAND_STORAGE_SECRET_ACCESS_KEY}}", secret_key)
    .replace("{{BRAND_POCKETBASE_SUPERUSER_EMAIL}}", pb_email)
    .replace("{{BRAND_POCKETBASE_SUPERUSER_PASSWORD}}", pb_password)
    .replace("{{BRAND_IMAGE}}", image_ref))
PYBRAND

python3 - "${OSS_ENV_TPL}" "${OSS_POCKETBASE_SUPERUSER_EMAIL}" "${OSS_POCKETBASE_SUPERUSER_PASSWORD}" "${OSS_IMAGE}" > "${OSS_ENV}" <<'PYOSS'
import sys
template = open(sys.argv[1]).read()
pb_email, pb_password, image_ref = sys.argv[2:]
print(template
    .replace("{{OSS_POCKETBASE_SUPERUSER_EMAIL}}", pb_email)
    .replace("{{OSS_POCKETBASE_SUPERUSER_PASSWORD}}", pb_password)
    .replace("{{OSS_IMAGE}}", image_ref))
PYOSS

CONTENT_ENV="${TMP_DIR}/content.env"
python3 - "${CONTENT_ENV_TPL}" "${CONTENT_IMAGE}" > "${CONTENT_ENV}" <<'PYCONTENT'
import sys
template = open(sys.argv[1]).read()
print(template.replace("{{CONTENT_IMAGE}}", sys.argv[2]))
PYCONTENT

python3 - "${DASHBOARD_ENV_TPL}" "${DASHBOARD_SECRET_ENCRYPTION_KEY}" "${DASHBOARD_IMAGE}" > "${DASHBOARD_ENV}" <<'PYDASHBOARD'
import sys
from pathlib import Path
template = Path(sys.argv[1]).read_text()
secret, image_ref = sys.argv[2:]
result = template.replace("{{DASHBOARD_SECRET_ENCRYPTION_KEY}}", secret)
result = result.replace("{{DASHBOARD_IMAGE}}", image_ref)
if "{{" in result or "}}" in result:
    raise SystemExit("dashboard env still contains placeholder")
print(result, end="")
PYDASHBOARD

python3 - "${DOCUMENTS_ENV_TPL}" "${DOCUMENTS_IMAGE}" > "${DOCUMENTS_ENV}" <<'PYDOCUMENTS'
import sys
from pathlib import Path
template = Path(sys.argv[1]).read_text()
image_ref = sys.argv[2]
result = template.replace("{{DOCUMENTS_IMAGE}}", image_ref)
if "{{" in result or "}}" in result:
    raise SystemExit("documents env still contains placeholder")
print(result, end="")
PYDOCUMENTS

python3 - "${GARAGE_BOOTSTRAP_ENV}" "${BRAND_STORAGE_ACCESS_KEY_ID}" "${BRAND_STORAGE_SECRET_ACCESS_KEY}" "${J12Z_ASSETS_GARAGE_ACCESS_KEY_ID}" "${J12Z_ASSETS_GARAGE_SECRET_ACCESS_KEY}" "${GARAGE_THUMBNAIL_WORKER_ACCESS_KEY_ID}" "${GARAGE_THUMBNAIL_WORKER_SECRET_ACCESS_KEY}" <<'PYBOOTSTRAP'
import shlex, sys
out, brand_key_id, brand_secret_key, j12z_key_id, j12z_secret_key, thumb_key_id, thumb_secret_key = sys.argv[1:]
with open(out, "w", encoding="utf-8") as fh:
    fh.write(f"BRAND_GARAGE_ACCESS_KEY_ID={shlex.quote(brand_key_id)}\n")
    fh.write(f"BRAND_GARAGE_SECRET_ACCESS_KEY={shlex.quote(brand_secret_key)}\n")
    fh.write(f"J12Z_ASSETS_GARAGE_ACCESS_KEY_ID={shlex.quote(j12z_key_id)}\n")
    fh.write(f"J12Z_ASSETS_GARAGE_SECRET_ACCESS_KEY={shlex.quote(j12z_secret_key)}\n")
    fh.write(f"GARAGE_THUMBNAIL_WORKER_ACCESS_KEY_ID={shlex.quote(thumb_key_id)}\n")
    fh.write(f"GARAGE_THUMBNAIL_WORKER_SECRET_ACCESS_KEY={shlex.quote(thumb_secret_key)}\n")
PYBOOTSTRAP
chmod 600 "${GARAGE_BOOTSTRAP_ENV}"

python3 - "${GARAGE_THUMBNAIL_WORKER_ENV}" "${GARAGE_THUMBNAIL_WORKER_ACCESS_KEY_ID}" "${GARAGE_THUMBNAIL_WORKER_SECRET_ACCESS_KEY}" <<'PYTHUMBENV'
import shlex, sys
out, key_id, secret_key = sys.argv[1:]
with open(out, "w", encoding="utf-8") as fh:
    fh.write(f"S3_ACCESS_KEY_ID={shlex.quote(key_id)}\n")
    fh.write(f"S3_SECRET_ACCESS_KEY={shlex.quote(secret_key)}\n")
PYTHUMBENV
chmod 600 "${GARAGE_THUMBNAIL_WORKER_ENV}"

python3 - "${GITEA_LARGE_RUNNER_ENV_TPL}" "${GITEA_LARGE_RUNNER_ENV}" 3<<<"${GITEA_LARGE_RUNNER_REGISTRATION_TOKEN}" <<'PYRUNNERENV'
import sys
from pathlib import Path

template = Path(sys.argv[1]).read_text()
out = Path(sys.argv[2])
token = Path("/dev/fd/3").read_text().rstrip("\n")
result = template.replace("CHANGE_ME_RENDERED_BY_SOPS", token)
if "CHANGE_ME" in result:
    raise SystemExit("runner env still contains placeholder")
out.write_text(result)
PYRUNNERENV
chmod 600 "${GITEA_LARGE_RUNNER_ENV}"

REMOTE_STAGE="/var/lib/poppy-deploy"
ssh "${SSH_HOST}" "mkdir -p '${REMOTE_STAGE}' && chmod 700 '${REMOTE_STAGE}'"

echo "[INFO] Copying files to ${SSH_HOST}:${REMOTE_STAGE}/"
scp -q "${RCLONE_CONF}" "${SSH_HOST}:${REMOTE_STAGE}/rclone.conf"
scp -q "${SYNC_SCRIPT}" "${SSH_HOST}:${REMOTE_STAGE}/sync-capsule.sh"
scp -q "${CRON_LINE_FILE}" "${SSH_HOST}:${REMOTE_STAGE}/cron-line.txt"
scp -q "${REMOTE_APPLY}" "${SSH_HOST}:${REMOTE_STAGE}/apply-remote.sh"
scp -q "${GARAGE_BOOTSTRAP_ENV}" "${SSH_HOST}:${REMOTE_STAGE}/garage-bootstrap.env"

# Backup scripts
scp -q "${MEMOS_BACKUP}" "${SSH_HOST}:${REMOTE_STAGE}/memos-backup.sh"
scp -q "${MEMOS_UPLOAD}" "${SSH_HOST}:${REMOTE_STAGE}/memos-upload-backups.sh"
scp -q "${MEMOS_S3_BACKUP}" "${SSH_HOST}:${REMOTE_STAGE}/memos-backup-s3.sh"
scp -q "${MEMOS_STORAGE_INIT}" "${SSH_HOST}:${REMOTE_STAGE}/memos-storage-init.sh"
scp -q "${MEMOS_STORAGE_MIGRATE}" "${SSH_HOST}:${REMOTE_STAGE}/memos-storage-migrate.sh"

# Systemd backup units
scp -q "${MEMOS_BACKUP_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/memos-backup.service"
scp -q "${MEMOS_BACKUP_TMR}" "${SSH_HOST}:${REMOTE_STAGE}/memos-backup.timer"
scp -q "${MEMOS_S3_BACKUP_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/memos-s3-backup.service"
scp -q "${MEMOS_S3_BACKUP_TMR}" "${SSH_HOST}:${REMOTE_STAGE}/memos-s3-backup.timer"

# App compose + env
scp -q "${TWENTY_COMPOSE}" "${SSH_HOST}:${REMOTE_STAGE}/twenty-compose.yml"
scp -q "${TMP_DIR}/twenty.env" "${SSH_HOST}:${REMOTE_STAGE}/twenty.env"
scp -q "${MEMOS_COMPOSE}" "${SSH_HOST}:${REMOTE_STAGE}/memos-compose.yml"
scp -q "${MEMOS_ENV}" "${SSH_HOST}:${REMOTE_STAGE}/memos.env"
scp -q "${INSPIRATION_COMPOSE}" "${SSH_HOST}:${REMOTE_STAGE}/inspiration-compose.yml"
scp -q "${INSPIRATION_ENV}" "${SSH_HOST}:${REMOTE_STAGE}/inspiration.env"
scp -q "${TMP_DIR}/memos.env.s3" "${SSH_HOST}:${REMOTE_STAGE}/memos.env.s3"
scp -q "${GARAGE_COMPOSE}" "${SSH_HOST}:${REMOTE_STAGE}/garage-compose.yml"
scp -q "${GARAGE_CONFIG}" "${SSH_HOST}:${REMOTE_STAGE}/garage-prod.toml"
scp -q "${GARAGE_THUMBNAIL_WORKER_CONTAINERFILE}" "${SSH_HOST}:${REMOTE_STAGE}/garage-thumbnail-worker-Containerfile"
scp -q "${GARAGE_THUMBNAIL_WORKER}" "${SSH_HOST}:${REMOTE_STAGE}/garage-thumbnail-worker.py"
scp -q "${GARAGE_THUMBNAIL_WORKER_ENV}" "${SSH_HOST}:${REMOTE_STAGE}/garage-thumbnail-worker.env"
scp -q "${MIMIFIT_RESOLVER_COMPOSE}" "${SSH_HOST}:${REMOTE_STAGE}/mimifit-signed-url-resolver-compose.yml"
scp -q "${MIMIFIT_RESOLVER_CONTAINERFILE}" "${SSH_HOST}:${REMOTE_STAGE}/mimifit-signed-url-resolver-Containerfile"
scp -q "${MIMIFIT_RESOLVER_PACKAGE_JSON}" "${SSH_HOST}:${REMOTE_STAGE}/mimifit-signed-url-resolver-package.json"
scp -q "${MIMIFIT_RESOLVER_SRC}" "${SSH_HOST}:${REMOTE_STAGE}/mimifit-signed-url-resolver-index.ts"
scp -q "${MIMIFIT_RESOLVER_ENV}" "${SSH_HOST}:${REMOTE_STAGE}/mimifit-signed-url-resolver.env"
scp -q "${IMAGIA_COMPOSE}" "${SSH_HOST}:${REMOTE_STAGE}/imagia-compose.yml"
scp -q "${IMAGIA_ENV}" "${SSH_HOST}:${REMOTE_STAGE}/imagia.env"
scp -q "${BRAND_COMPOSE}" "${SSH_HOST}:${REMOTE_STAGE}/brand-compose.yml"
scp -q "${BRAND_ENV}" "${SSH_HOST}:${REMOTE_STAGE}/brand.env"
scp -q "${OSS_COMPOSE}" "${SSH_HOST}:${REMOTE_STAGE}/oss-compose.yml"
scp -q "${OSS_ENV}" "${SSH_HOST}:${REMOTE_STAGE}/oss.env"
scp -q "${CONTENT_COMPOSE}" "${SSH_HOST}:${REMOTE_STAGE}/content-compose.yml"
scp -q "${CONTENT_ENV}" "${SSH_HOST}:${REMOTE_STAGE}/content.env"
scp -q "${DASHBOARD_COMPOSE}" "${SSH_HOST}:${REMOTE_STAGE}/dashboard-compose.yml"
scp -q "${DASHBOARD_ENV}" "${SSH_HOST}:${REMOTE_STAGE}/dashboard.env"
scp -q "${DOCUMENTS_COMPOSE}" "${SSH_HOST}:${REMOTE_STAGE}/documents-compose.yml"
scp -q "${DOCUMENTS_ENV}" "${SSH_HOST}:${REMOTE_STAGE}/documents.env"
scp -q "${CONTENT_KIWI_CONFIG}" "${SSH_HOST}:${REMOTE_STAGE}/content-kiwi-config.toml"
scp -q "${CONTENT_PUBLISH_ENV_TPL}" "${SSH_HOST}:${REMOTE_STAGE}/content-publish.env.template"
scp -q "${CONTENT_PUBLISH_SCRIPT}" "${SSH_HOST}:${REMOTE_STAGE}/content-pull-publish.sh"
scp -q "${CONTENT_PUBLISH_STATUS_SCRIPT}" "${SSH_HOST}:${REMOTE_STAGE}/content-publish-status.sh"
scp -q "${CONTENT_TRIGGER_PUBLISH_SCRIPT}" "${SSH_HOST}:${REMOTE_STAGE}/content-trigger-publish.sh"
scp -q "${ASTER_TASK_SCRIPT}" "${SSH_HOST}:${REMOTE_STAGE}/aster-pi-task-run.sh"
scp -q "${GITEA_LARGE_RUNNER_CONFIG}" "${SSH_HOST}:${REMOTE_STAGE}/gitea-large-runner-config.yaml"
scp -q "${GITEA_LARGE_RUNNER_ENV_TPL}" "${SSH_HOST}:${REMOTE_STAGE}/gitea-large-runner.env.template"
scp -q "${GITEA_LARGE_RUNNER_ENV}" "${SSH_HOST}:${REMOTE_STAGE}/gitea-large-runner.env"
scp -q "${GITEA_LARGE_RUNNER_PREPARE}" "${SSH_HOST}:${REMOTE_STAGE}/gitea-large-runner-prepare-podman-api.sh"
scp -q "${GITEA_LARGE_RUNNER_BUILDKIT_CHECK}" "${SSH_HOST}:${REMOTE_STAGE}/gitea-large-runner-check-buildkit-resource-limits.sh"
scp -q "${GITEA_LARGE_RUNNER_PODMAN_API_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/podman-api-large-runner.service"
scp -q "${GITEA_LARGE_RUNNER_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/podman-gitea-large-runner.service"
scp -q "${LOGIND_NO_SUSPEND_CONF}" "${SSH_HOST}:${REMOTE_STAGE}/logind-10-server-no-suspend.conf"

# App systemd units
scp -q "${TWENTY_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/twenty.service"
scp -q "${MIMIFIT_RESOLVER_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/mimifit-signed-url-resolver.service"
scp -q "${IMAGIA_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/imagia.service"
scp -q "${BRAND_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/brand.service"
scp -q "${OSS_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/oss.service"
scp -q "${CONTENT_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/content.service"
scp -q "${CONTENT_PUBLISH_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/content-publish.service"
scp -q "${CONTENT_PUBLISH_TMR}" "${SSH_HOST}:${REMOTE_STAGE}/content-publish.timer"
scp -q "${DASHBOARD_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/dashboard.service"
scp -q "${DOCUMENTS_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/documents.service"

# Restic
scp -q "${TMP_DIR}/restic.env" "${SSH_HOST}:${REMOTE_STAGE}/restic.env"
scp -q "${RESTIC_INIT}" "${SSH_HOST}:${REMOTE_STAGE}/restic-init.sh"
scp -q "${RESTIC_PRUNE}" "${SSH_HOST}:${REMOTE_STAGE}/restic-prune.sh"
scp -q "${RESTIC_PRUNE_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/restic-prune.service"
scp -q "${RESTIC_PRUNE_TMR}" "${SSH_HOST}:${REMOTE_STAGE}/restic-prune.timer"
scp -q "${RESTIC_RESTORE}" "${SSH_HOST}:${REMOTE_STAGE}/restic-restore.sh"
scp -q "${RESTIC_RESTORE_STACK}" "${SSH_HOST}:${REMOTE_STAGE}/restic-restore-stack.sh"
scp -q "${RESTIC_MEMOS_BACKUP}" "${SSH_HOST}:${REMOTE_STAGE}/memos-restic-backup.sh"
scp -q "${RESTIC_INSPIRATION_BACKUP}" "${SSH_HOST}:${REMOTE_STAGE}/inspiration-restic-backup.sh"
scp -q "${RESTIC_TWENTY_BACKUP}" "${SSH_HOST}:${REMOTE_STAGE}/twenty-restic-backup.sh"
scp -q "${RESTIC_GARAGE_BACKUP}" "${SSH_HOST}:${REMOTE_STAGE}/garage-restic-backup.sh"
scp -q "${RESTIC_IMAGIA_BACKUP}" "${SSH_HOST}:${REMOTE_STAGE}/imagia-restic-backup.sh"
scp -q "${RESTIC_BRAND_BACKUP}" "${SSH_HOST}:${REMOTE_STAGE}/brand-restic-backup.sh"
scp -q "${RESTIC_OSS_BACKUP}" "${SSH_HOST}:${REMOTE_STAGE}/oss-restic-backup.sh"
scp -q "${RESTIC_DASHBOARD_BACKUP}" "${SSH_HOST}:${REMOTE_STAGE}/dashboard-restic-backup.sh"
scp -q "${RESTIC_SMOKE_ALL}" "${SSH_HOST}:${REMOTE_STAGE}/restic-smoke-restore-all.sh"
scp -q "${RESTIC_SNAPSHOTS_METRICS}" "${SSH_HOST}:${REMOTE_STAGE}/restic-snapshots-metrics.sh"
scp -q "${RESTIC_SNAPSHOTS_METRICS_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/restic-snapshots-metrics.service"
scp -q "${RESTIC_SNAPSHOTS_METRICS_TMR}" "${SSH_HOST}:${REMOTE_STAGE}/restic-snapshots-metrics.timer"
scp -q "${NODE_EXPORTER_DEFAULT}" "${SSH_HOST}:${REMOTE_STAGE}/prometheus-node-exporter.default"
scp -q "${MEMOS_RESTIC_BACKUP_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/memos-restic-backup.service"
scp -q "${MEMOS_RESTIC_BACKUP_TMR}" "${SSH_HOST}:${REMOTE_STAGE}/memos-restic-backup.timer"
scp -q "${INSPIRATION_RESTIC_BACKUP_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/inspiration-restic-backup.service"
scp -q "${INSPIRATION_RESTIC_BACKUP_TMR}" "${SSH_HOST}:${REMOTE_STAGE}/inspiration-restic-backup.timer"
scp -q "${TWENTY_RESTIC_BACKUP_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/twenty-restic-backup.service"
scp -q "${TWENTY_RESTIC_BACKUP_TMR}" "${SSH_HOST}:${REMOTE_STAGE}/twenty-restic-backup.timer"
scp -q "${GARAGE_RESTIC_BACKUP_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/garage-restic-backup.service"
scp -q "${GARAGE_RESTIC_BACKUP_TMR}" "${SSH_HOST}:${REMOTE_STAGE}/garage-restic-backup.timer"
scp -q "${IMAGIA_RESTIC_BACKUP_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/imagia-restic-backup.service"
scp -q "${IMAGIA_RESTIC_BACKUP_TMR}" "${SSH_HOST}:${REMOTE_STAGE}/imagia-restic-backup.timer"
scp -q "${BRAND_RESTIC_BACKUP_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/brand-restic-backup.service"
scp -q "${BRAND_RESTIC_BACKUP_TMR}" "${SSH_HOST}:${REMOTE_STAGE}/brand-restic-backup.timer"
scp -q "${OSS_RESTIC_BACKUP_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/oss-restic-backup.service"
scp -q "${OSS_RESTIC_BACKUP_TMR}" "${SSH_HOST}:${REMOTE_STAGE}/oss-restic-backup.timer"
scp -q "${DASHBOARD_RESTIC_BACKUP_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/dashboard-restic-backup.service"
scp -q "${DASHBOARD_RESTIC_BACKUP_TMR}" "${SSH_HOST}:${REMOTE_STAGE}/dashboard-restic-backup.timer"

# Twenty backup
scp -q "${TWENTY_BACKUP}" "${SSH_HOST}:${REMOTE_STAGE}/twenty-backup.sh"
scp -q "${TWENTY_BACKUP_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/twenty-backup.service"
scp -q "${TWENTY_BACKUP_TMR}" "${SSH_HOST}:${REMOTE_STAGE}/twenty-backup.timer"
scp -q "${MEMOS_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/memos.service"
scp -q "${INSPIRATION_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/inspiration.service"
scp -q "${GARAGE_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/garage.service"

# Garage scripts
scp -q "${GARAGE_BOOTSTRAP}" "${SSH_HOST}:${REMOTE_STAGE}/garage-bootstrap.sh"
scp -q "${GARAGE_THUMBNAIL_BACKFILL}" "${SSH_HOST}:${REMOTE_STAGE}/garage-thumbnail-backfill.sh"

# S3 scripts
scp -q "${MEMOS_S3_BACKUP}" "${SSH_HOST}:${REMOTE_STAGE}/memos-backup-s3.sh"
scp -q "${MEMOS_STORAGE_INIT}" "${SSH_HOST}:${REMOTE_STAGE}/memos-storage-init.sh"
scp -q "${MEMOS_STORAGE_MIGRATE}" "${SSH_HOST}:${REMOTE_STAGE}/memos-storage-migrate.sh"

# AGENTS.md -> /root/ (permanent, doc for anyone SSHing)
scp -q "${REPO_ROOT}/hosts/poppy/AGENTS.md" "${SSH_HOST}:/root/AGENTS.md"

if [[ "${MODE}" == "dry-run" ]]; then
  ssh "${SSH_HOST}" "chmod 700 '${REMOTE_STAGE}/apply-remote.sh' && STAGE_DIR='${REMOTE_STAGE}' '${REMOTE_STAGE}/apply-remote.sh' --dry-run"
else
  ssh "${SSH_HOST}" "chmod 700 '${REMOTE_STAGE}/apply-remote.sh' && STAGE_DIR='${REMOTE_STAGE}' '${REMOTE_STAGE}/apply-remote.sh'"
fi

echo "[INFO] ${MODE} completed for ${SSH_HOST}"
