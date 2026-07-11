#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SECRETS_FILE="${REPO_ROOT}/secrets/poppy.yaml"
VERIFY_SCRIPT="${REPO_ROOT}/hosts/poppy/scripts/verify-drive-target.sh"

INSPIRATION_ENV_TPL="${REPO_ROOT}/hosts/poppy/apps/inspiration/.env.template"
INSPIRATION_RELEASE_ENV="${REPO_ROOT}/hosts/poppy/apps/inspiration/release.conf"
GARAGE_CONFIG_TPL="${REPO_ROOT}/hosts/poppy/apps/garage/garage-prod.toml.template"
GARAGE_THUMBNAIL_WORKER_CONTAINERFILE="${REPO_ROOT}/hosts/poppy/apps/garage/thumbnail-worker/Containerfile"
GARAGE_THUMBNAIL_WORKER="${REPO_ROOT}/hosts/poppy/apps/garage/thumbnail-worker/worker.py"
MEMOS_ENV_TPL="${REPO_ROOT}/hosts/poppy/apps/memos/.env.template"
MEMOS_RELEASE_ENV="${REPO_ROOT}/hosts/poppy/apps/memos/release.conf"
MEMOS_ENV_S3_TPL="${REPO_ROOT}/hosts/poppy/apps/memos/.env.template.s3"
TWENTY_ENV_TPL="${REPO_ROOT}/hosts/poppy/apps/twenty/.env.template"
IMAGIA_COMPOSE="${REPO_ROOT}/hosts/poppy/apps/imagia/compose.yml"
IMAGIA_ENV_TPL="${REPO_ROOT}/hosts/poppy/apps/imagia/.env.template"
IMAGIA_RELEASE_ENV="${REPO_ROOT}/hosts/poppy/apps/imagia/release.conf"
IMAGIA_SVC="${REPO_ROOT}/hosts/poppy/systemd/imagia.service"
BRAND_COMPOSE="${REPO_ROOT}/hosts/poppy/apps/brand/compose.yml"
BRAND_ENV_TPL="${REPO_ROOT}/hosts/poppy/apps/brand/.env.template"
BRAND_RELEASE_ENV="${REPO_ROOT}/hosts/poppy/apps/brand/release.conf"
BRAND_SVC="${REPO_ROOT}/hosts/poppy/systemd/brand.service"
OSS_COMPOSE="${REPO_ROOT}/hosts/poppy/apps/oss/compose.yml"
OSS_ENV_TPL="${REPO_ROOT}/hosts/poppy/apps/oss/.env.template"
OSS_RELEASE_ENV="${REPO_ROOT}/hosts/poppy/apps/oss/release.conf"
OSS_SVC="${REPO_ROOT}/hosts/poppy/systemd/oss.service"
CONTENT_COMPOSE="${REPO_ROOT}/hosts/poppy/apps/content/compose.yml"
CONTENT_ENV_TPL="${REPO_ROOT}/hosts/poppy/apps/content/.env.template"
CONTENT_KIWI_CONFIG="${REPO_ROOT}/hosts/poppy/apps/content/kiwi-config.toml"
CONTENT_RELEASE_ENV="${REPO_ROOT}/hosts/poppy/apps/content/release.conf"
DASHBOARD_COMPOSE="${REPO_ROOT}/hosts/poppy/apps/dashboard/compose.yml"
DASHBOARD_ENV_TPL="${REPO_ROOT}/hosts/poppy/apps/dashboard/.env.template"
DASHBOARD_RELEASE_ENV="${REPO_ROOT}/hosts/poppy/apps/dashboard/release.conf"
DASHBOARD_SVC="${REPO_ROOT}/hosts/poppy/systemd/dashboard.service"
DOCUMENTS_COMPOSE="${REPO_ROOT}/hosts/poppy/apps/documents/compose.yml"
DOCUMENTS_ENV_TPL="${REPO_ROOT}/hosts/poppy/apps/documents/.env.template"
DOCUMENTS_RELEASE_ENV="${REPO_ROOT}/hosts/poppy/apps/documents/release.conf"
DOCUMENTS_SVC="${REPO_ROOT}/hosts/poppy/systemd/documents.service"
CONTENT_SVC="${REPO_ROOT}/hosts/poppy/systemd/content.service"
CONTENT_PUBLISH_ENV_TPL="${REPO_ROOT}/hosts/poppy/apps/content/publish.env.template"
CONTENT_PUBLISH_SCRIPT="${REPO_ROOT}/hosts/poppy/scripts/content-pull-publish.sh"
CONTENT_PUBLISH_STATUS_SCRIPT="${REPO_ROOT}/hosts/poppy/scripts/content-publish-status.sh"
CONTENT_TRIGGER_PUBLISH_SCRIPT="${REPO_ROOT}/hosts/poppy/scripts/content-trigger-publish.sh"
CONTENT_PUBLISH_SVC="${REPO_ROOT}/hosts/poppy/systemd/content-publish.service"
CONTENT_PUBLISH_TMR="${REPO_ROOT}/hosts/poppy/systemd/content-publish.timer"
ASTER_TASK_SCRIPT="${REPO_ROOT}/hosts/aster/scripts/pi-task-run.sh"
OSS_RESTIC_BACKUP="${REPO_ROOT}/hosts/poppy/scripts/restic/oss-restic-backup.sh"
OSS_RESTIC_BACKUP_SVC="${REPO_ROOT}/hosts/poppy/systemd/oss-restic-backup.service"
OSS_RESTIC_BACKUP_TMR="${REPO_ROOT}/hosts/poppy/systemd/oss-restic-backup.timer"
DASHBOARD_RESTIC_BACKUP="${REPO_ROOT}/hosts/poppy/scripts/restic/dashboard-restic-backup.sh"
DASHBOARD_RESTIC_BACKUP_SVC="${REPO_ROOT}/hosts/poppy/systemd/dashboard-restic-backup.service"
DASHBOARD_RESTIC_BACKUP_TMR="${REPO_ROOT}/hosts/poppy/systemd/dashboard-restic-backup.timer"
MIMIFIT_RESOLVER_ENV_TPL="${REPO_ROOT}/hosts/poppy/apps/mimifit-signed-url-resolver/.env.template"
GITEA_LARGE_RUNNER_DIR="${REPO_ROOT}/hosts/poppy/runners/gitea-large-runner"
GITEA_LARGE_RUNNER_CONFIG="${GITEA_LARGE_RUNNER_DIR}/config.yaml.template"
GITEA_LARGE_RUNNER_ENV_TPL="${GITEA_LARGE_RUNNER_DIR}/runner.env.template"
GITEA_LARGE_RUNNER_PREPARE="${GITEA_LARGE_RUNNER_DIR}/prepare-podman-api.sh"
GITEA_LARGE_RUNNER_BUILDKIT_CHECK="${GITEA_LARGE_RUNNER_DIR}/check-buildkit-resource-limits.sh"
GITEA_LARGE_RUNNER_PODMAN_API_SVC="${GITEA_LARGE_RUNNER_DIR}/podman-api-large-runner.service"
GITEA_LARGE_RUNNER_SVC="${GITEA_LARGE_RUNNER_DIR}/podman-gitea-large-runner.service"
LOGIND_NO_SUSPEND_CONF="${REPO_ROOT}/hosts/poppy/systemd/logind.conf.d/10-server-no-suspend.conf"

command -v sops >/dev/null 2>&1 || { echo "[ERROR] missing sops" >&2; exit 1; }
command -v yq >/dev/null 2>&1 || { echo "[ERROR] missing yq" >&2; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "[ERROR] missing python3" >&2; exit 1; }
[[ -f "${SECRETS_FILE}" ]] || { echo "[ERROR] missing ${SECRETS_FILE}" >&2; exit 1; }
[[ -f "${VERIFY_SCRIPT}" ]] || { echo "[ERROR] missing ${VERIFY_SCRIPT}" >&2; exit 1; }
[[ -f "${GARAGE_CONFIG_TPL}" ]] || { echo "[ERROR] missing ${GARAGE_CONFIG_TPL}" >&2; exit 1; }
[[ -f "${GARAGE_THUMBNAIL_WORKER_CONTAINERFILE}" ]] || { echo "[ERROR] missing ${GARAGE_THUMBNAIL_WORKER_CONTAINERFILE}" >&2; exit 1; }
[[ -f "${GARAGE_THUMBNAIL_WORKER}" ]] || { echo "[ERROR] missing ${GARAGE_THUMBNAIL_WORKER}" >&2; exit 1; }
[[ -f "${INSPIRATION_ENV_TPL}" ]] || { echo "[ERROR] missing ${INSPIRATION_ENV_TPL}" >&2; exit 1; }
[[ -f "${MEMOS_ENV_TPL}" ]] || { echo "[ERROR] missing ${MEMOS_ENV_TPL}" >&2; exit 1; }
[[ -f "${MEMOS_RELEASE_ENV}" ]] || { echo "[ERROR] missing ${MEMOS_RELEASE_ENV}" >&2; exit 1; }
[[ -f "${INSPIRATION_RELEASE_ENV}" ]] || { echo "[ERROR] missing ${INSPIRATION_RELEASE_ENV}" >&2; exit 1; }
[[ -f "${IMAGIA_COMPOSE}" ]] || { echo "[ERROR] missing ${IMAGIA_COMPOSE}" >&2; exit 1; }
[[ -f "${IMAGIA_ENV_TPL}" ]] || { echo "[ERROR] missing ${IMAGIA_ENV_TPL}" >&2; exit 1; }
[[ -f "${IMAGIA_RELEASE_ENV}" ]] || { echo "[ERROR] missing ${IMAGIA_RELEASE_ENV}" >&2; exit 1; }
[[ -f "${IMAGIA_SVC}" ]] || { echo "[ERROR] missing ${IMAGIA_SVC}" >&2; exit 1; }
[[ -f "${BRAND_COMPOSE}" ]] || { echo "[ERROR] missing ${BRAND_COMPOSE}" >&2; exit 1; }
[[ -f "${BRAND_ENV_TPL}" ]] || { echo "[ERROR] missing ${BRAND_ENV_TPL}" >&2; exit 1; }
[[ -f "${BRAND_RELEASE_ENV}" ]] || { echo "[ERROR] missing ${BRAND_RELEASE_ENV}" >&2; exit 1; }
[[ -f "${BRAND_SVC}" ]] || { echo "[ERROR] missing ${BRAND_SVC}" >&2; exit 1; }
[[ -f "${OSS_COMPOSE}" ]] || { echo "[ERROR] missing ${OSS_COMPOSE}" >&2; exit 1; }
[[ -f "${OSS_ENV_TPL}" ]] || { echo "[ERROR] missing ${OSS_ENV_TPL}" >&2; exit 1; }
[[ -f "${OSS_RELEASE_ENV}" ]] || { echo "[ERROR] missing ${OSS_RELEASE_ENV}" >&2; exit 1; }
[[ -f "${OSS_SVC}" ]] || { echo "[ERROR] missing ${OSS_SVC}" >&2; exit 1; }
[[ -f "${CONTENT_COMPOSE}" ]] || { echo "[ERROR] missing ${CONTENT_COMPOSE}" >&2; exit 1; }
[[ -f "${CONTENT_ENV_TPL}" ]] || { echo "[ERROR] missing ${CONTENT_ENV_TPL}" >&2; exit 1; }
[[ -f "${CONTENT_KIWI_CONFIG}" ]] || { echo "[ERROR] missing ${CONTENT_KIWI_CONFIG}" >&2; exit 1; }
[[ -f "${CONTENT_RELEASE_ENV}" ]] || { echo "[ERROR] missing ${CONTENT_RELEASE_ENV}" >&2; exit 1; }
[[ -f "${DASHBOARD_COMPOSE}" ]] || { echo "[ERROR] missing ${DASHBOARD_COMPOSE}" >&2; exit 1; }
[[ -f "${DASHBOARD_ENV_TPL}" ]] || { echo "[ERROR] missing ${DASHBOARD_ENV_TPL}" >&2; exit 1; }
[[ -f "${DASHBOARD_RELEASE_ENV}" ]] || { echo "[ERROR] missing ${DASHBOARD_RELEASE_ENV}" >&2; exit 1; }
[[ -f "${DASHBOARD_SVC}" ]] || { echo "[ERROR] missing ${DASHBOARD_SVC}" >&2; exit 1; }
[[ -f "${DOCUMENTS_COMPOSE}" ]] || { echo "[ERROR] missing ${DOCUMENTS_COMPOSE}" >&2; exit 1; }
[[ -f "${DOCUMENTS_ENV_TPL}" ]] || { echo "[ERROR] missing ${DOCUMENTS_ENV_TPL}" >&2; exit 1; }
[[ -f "${DOCUMENTS_RELEASE_ENV}" ]] || { echo "[ERROR] missing ${DOCUMENTS_RELEASE_ENV}" >&2; exit 1; }
[[ -f "${DOCUMENTS_SVC}" ]] || { echo "[ERROR] missing ${DOCUMENTS_SVC}" >&2; exit 1; }
[[ -f "${CONTENT_SVC}" ]] || { echo "[ERROR] missing ${CONTENT_SVC}" >&2; exit 1; }
[[ -f "${CONTENT_PUBLISH_ENV_TPL}" ]] || { echo "[ERROR] missing ${CONTENT_PUBLISH_ENV_TPL}" >&2; exit 1; }
[[ -f "${CONTENT_PUBLISH_SCRIPT}" ]] || { echo "[ERROR] missing ${CONTENT_PUBLISH_SCRIPT}" >&2; exit 1; }
[[ -f "${CONTENT_PUBLISH_STATUS_SCRIPT}" ]] || { echo "[ERROR] missing ${CONTENT_PUBLISH_STATUS_SCRIPT}" >&2; exit 1; }
[[ -f "${CONTENT_TRIGGER_PUBLISH_SCRIPT}" ]] || { echo "[ERROR] missing ${CONTENT_TRIGGER_PUBLISH_SCRIPT}" >&2; exit 1; }
[[ -f "${CONTENT_PUBLISH_SVC}" ]] || { echo "[ERROR] missing ${CONTENT_PUBLISH_SVC}" >&2; exit 1; }
[[ -f "${CONTENT_PUBLISH_TMR}" ]] || { echo "[ERROR] missing ${CONTENT_PUBLISH_TMR}" >&2; exit 1; }
[[ -f "${ASTER_TASK_SCRIPT}" ]] || { echo "[ERROR] missing ${ASTER_TASK_SCRIPT}" >&2; exit 1; }
[[ -f "${OSS_RESTIC_BACKUP}" ]] || { echo "[ERROR] missing ${OSS_RESTIC_BACKUP}" >&2; exit 1; }
[[ -f "${OSS_RESTIC_BACKUP_SVC}" ]] || { echo "[ERROR] missing ${OSS_RESTIC_BACKUP_SVC}" >&2; exit 1; }
[[ -f "${OSS_RESTIC_BACKUP_TMR}" ]] || { echo "[ERROR] missing ${OSS_RESTIC_BACKUP_TMR}" >&2; exit 1; }
[[ -f "${DASHBOARD_RESTIC_BACKUP}" ]] || { echo "[ERROR] missing ${DASHBOARD_RESTIC_BACKUP}" >&2; exit 1; }
[[ -f "${DASHBOARD_RESTIC_BACKUP_SVC}" ]] || { echo "[ERROR] missing ${DASHBOARD_RESTIC_BACKUP_SVC}" >&2; exit 1; }
[[ -f "${DASHBOARD_RESTIC_BACKUP_TMR}" ]] || { echo "[ERROR] missing ${DASHBOARD_RESTIC_BACKUP_TMR}" >&2; exit 1; }
[[ -f "${MIMIFIT_RESOLVER_ENV_TPL}" ]] || { echo "[ERROR] missing ${MIMIFIT_RESOLVER_ENV_TPL}" >&2; exit 1; }
[[ -f "${GITEA_LARGE_RUNNER_CONFIG}" ]] || { echo "[ERROR] missing ${GITEA_LARGE_RUNNER_CONFIG}" >&2; exit 1; }
[[ -f "${GITEA_LARGE_RUNNER_ENV_TPL}" ]] || { echo "[ERROR] missing ${GITEA_LARGE_RUNNER_ENV_TPL}" >&2; exit 1; }
[[ -f "${GITEA_LARGE_RUNNER_PREPARE}" ]] || { echo "[ERROR] missing ${GITEA_LARGE_RUNNER_PREPARE}" >&2; exit 1; }
[[ -f "${GITEA_LARGE_RUNNER_BUILDKIT_CHECK}" ]] || { echo "[ERROR] missing ${GITEA_LARGE_RUNNER_BUILDKIT_CHECK}" >&2; exit 1; }
[[ -f "${GITEA_LARGE_RUNNER_PODMAN_API_SVC}" ]] || { echo "[ERROR] missing ${GITEA_LARGE_RUNNER_PODMAN_API_SVC}" >&2; exit 1; }
[[ -f "${GITEA_LARGE_RUNNER_SVC}" ]] || { echo "[ERROR] missing ${GITEA_LARGE_RUNNER_SVC}" >&2; exit 1; }
[[ -f "${LOGIND_NO_SUSPEND_CONF}" ]] || { echo "[ERROR] missing ${LOGIND_NO_SUSPEND_CONF}" >&2; exit 1; }

local_sha256() {
  local f="$1"
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "${f}" | awk '{print $1}'
  else
    shasum -a 256 "${f}" | awk '{print $1}'
  fi
}

require_pinned_image_ref() {
  local name="$1"
  local ref="$2"
  if [[ ! "${ref}" =~ ^[^[:space:]]+:[^[:space:]@]+@sha256:[0-9a-f]{64}$ ]]; then
    echo "[ERROR] ${name} must be pinned as <registry>/<image>:<tag>@sha256:<64-hex-digest>" >&2
    echo "[ERROR] got: ${ref}" >&2
    exit 1
  fi
  if [[ "${ref}" =~ @sha256:0{64}$ ]]; then
    echo "[ERROR] ${name} still uses placeholder zero digest" >&2
    echo "[ERROR] got: ${ref}" >&2
    exit 1
  fi
  echo "[OK] ${name} image pinned by tag+digest"
}

image_digest() {
  local ref="$1"
  printf '%s\n' "${ref##*@sha256:}"
}

umask 077
TMP_DIR="$(mktemp -d)"
TMP_DEC="${TMP_DIR}/poppy.dec.yaml"
MEMOS_ENV_EXPECTED="${TMP_DIR}/memos.env"
INSPIRATION_ENV_EXPECTED="${TMP_DIR}/inspiration.env"
GARAGE_CONFIG_EXPECTED="${TMP_DIR}/garage-prod.toml"
GARAGE_THUMBNAIL_WORKER_ENV_EXPECTED="${TMP_DIR}/garage-thumbnail-worker.env"
MEMOS_ENV_S3_EXPECTED="${TMP_DIR}/memos.env.s3"
TWENTY_ENV_EXPECTED="${TMP_DIR}/twenty.env"
IMAGIA_ENV_EXPECTED="${TMP_DIR}/imagia.env"
BRAND_ENV_EXPECTED="${TMP_DIR}/brand.env"
OSS_ENV_EXPECTED="${TMP_DIR}/oss.env"
CONTENT_ENV_EXPECTED="${TMP_DIR}/content.env"
MIMIFIT_RESOLVER_ENV_EXPECTED="${TMP_DIR}/mimifit-signed-url-resolver.env"
GITEA_LARGE_RUNNER_ENV_EXPECTED="${TMP_DIR}/gitea-large-runner.env"
DASHBOARD_ENV_EXPECTED="${TMP_DIR}/dashboard.env"
DOCUMENTS_ENV_EXPECTED="${TMP_DIR}/documents.env"
trap 'rm -rf "${TMP_DIR}"' EXIT

sops -d "${SECRETS_FILE}" > "${TMP_DEC}"

SSH_HOST="$(yq -r '.poppy.ssh_host' "${TMP_DEC}")"
EXPECTED_ROOT_FOLDER_ID="$(yq -r '.rclone.gdrive_capsule.root_folder_id' "${TMP_DEC}")"
DEST_SUBPATH="$(yq -r '.sync.destination_subpath' "${TMP_DEC}")"

# Generate expected env files exactly like deploy script
# Inspiration app selectors.
GARAGE_BUCKET="$(yq -r '.apps.inspiration.garage_bucket' "${TMP_DEC}")"
GARAGE_ACCESS_KEY_ID="$(yq -r '.apps.inspiration.garage_access_key_id' "${TMP_DEC}")"
GARAGE_SECRET_ACCESS_KEY="$(yq -r '.apps.inspiration.garage_secret_access_key' "${TMP_DEC}")"
GEMINI_API_KEY="$(yq -r '.apps.inspiration.gemini_api_key // ""' "${TMP_DEC}")"
# shellcheck disable=SC1090
source "${MEMOS_RELEASE_ENV}"
# shellcheck disable=SC1090
# shellcheck disable=SC1090
source "${INSPIRATION_RELEASE_ENV}"
# shellcheck disable=SC1090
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
require_pinned_image_ref "MEMOS_IMAGE" "${MEMOS_IMAGE}"
require_pinned_image_ref "INSPIRATION_IMAGE" "${INSPIRATION_IMAGE}"
require_pinned_image_ref "IMAGIA_IMAGE" "${IMAGIA_IMAGE}"
require_pinned_image_ref "BRAND_IMAGE" "${BRAND_IMAGE}"
require_pinned_image_ref "OSS_IMAGE" "${OSS_IMAGE}"
require_pinned_image_ref "CONTENT_IMAGE" "${CONTENT_IMAGE}"
require_pinned_image_ref "DASHBOARD_IMAGE" "${DASHBOARD_IMAGE}"
DOCUMENTS_IMAGE_ACTIVATION_READY=1
if [[ "${DOCUMENTS_IMAGE}" =~ @sha256:0{64}$ || "${DOCUMENTS_IMAGE}" =~ :v0[.]0[.]0-bootstrap@ ]]; then
  DOCUMENTS_IMAGE_ACTIVATION_READY=0
  echo "[WARN] DOCUMENTS_IMAGE is bootstrap; Documents files are expected, but service activation checks are skipped"
else
  require_pinned_image_ref "DOCUMENTS_IMAGE" "${DOCUMENTS_IMAGE}"
fi
MEMOS_IMAGE_DIGEST="$(image_digest "${MEMOS_IMAGE}")"
INSPIRATION_IMAGE_DIGEST="$(image_digest "${INSPIRATION_IMAGE}")"
IMAGIA_IMAGE_DIGEST="$(image_digest "${IMAGIA_IMAGE}")"
BRAND_IMAGE_DIGEST="$(image_digest "${BRAND_IMAGE}")"
OSS_IMAGE_DIGEST="$(image_digest "${OSS_IMAGE}")"
CONTENT_IMAGE_DIGEST="$(image_digest "${CONTENT_IMAGE}")"
DASHBOARD_IMAGE_DIGEST="$(image_digest "${DASHBOARD_IMAGE}")"
DOCUMENTS_IMAGE_DIGEST="$(image_digest "${DOCUMENTS_IMAGE}")"
GARAGE_RPC_SECRET="$(yq -r '.apps.garage.rpc_secret' "${TMP_DEC}")"
GARAGE_ADMIN_TOKEN="$(yq -r '.apps.garage.admin_token' "${TMP_DEC}")"
GARAGE_METRICS_TOKEN="$(yq -r '.apps.garage.metrics_token' "${TMP_DEC}")"
GARAGE_THUMBNAIL_WORKER_ACCESS_KEY_ID="$(yq -r '.apps.garage.thumbnail_worker_access_key_id' "${TMP_DEC}")"
GARAGE_THUMBNAIL_WORKER_SECRET_ACCESS_KEY="$(yq -r '.apps.garage.thumbnail_worker_secret_access_key' "${TMP_DEC}")"
MEMOS_GARAGE_ACCESS_KEY_ID="$(yq -r '.apps.memos.garage_access_key_id' "${TMP_DEC}")"
MEMOS_GARAGE_SECRET_ACCESS_KEY="$(yq -r '.apps.memos.garage_secret_access_key' "${TMP_DEC}")"
IMAGIA_GARAGE_ACCESS_KEY_ID="$(yq -r '.apps.imagia.garage_access_key_id' "${TMP_DEC}")"
IMAGIA_GARAGE_SECRET_ACCESS_KEY="$(yq -r '.apps.imagia.garage_secret_access_key' "${TMP_DEC}")"
BRAND_STORAGE_BUCKET="$(yq -r '.apps.brand.garage_bucket' "${TMP_DEC}")"
BRAND_STORAGE_ACCESS_KEY_ID="$(yq -r '.apps.brand.garage_access_key_id' "${TMP_DEC}")"
BRAND_STORAGE_SECRET_ACCESS_KEY="$(yq -r '.apps.brand.garage_secret_access_key' "${TMP_DEC}")"
J12Z_ASSETS_GARAGE_BUCKET="$(yq -r '.apps.j12z_assets.garage_bucket' "${TMP_DEC}")"
J12Z_ASSETS_GARAGE_ACCESS_KEY_ID="$(yq -r '.apps.j12z_assets.garage_access_key_id' "${TMP_DEC}")"
J12Z_ASSETS_GARAGE_SECRET_ACCESS_KEY="$(yq -r '.apps.j12z_assets.garage_secret_access_key' "${TMP_DEC}")"
if [[ "${J12Z_ASSETS_GARAGE_BUCKET}" != "j12z-assets" ]]; then
  echo "[ERROR] apps.j12z_assets.garage_bucket must be j12z-assets, got: ${J12Z_ASSETS_GARAGE_BUCKET}" >&2
  exit 1
fi
BRAND_POCKETBASE_SUPERUSER_EMAIL="$(yq -r '.apps.brand.pocketbase_superuser_email' "${TMP_DEC}")"
BRAND_POCKETBASE_SUPERUSER_PASSWORD="$(yq -r '.apps.brand.pocketbase_superuser_password' "${TMP_DEC}")"
OSS_POCKETBASE_SUPERUSER_EMAIL="$(yq -r '.apps.oss.pocketbase_superuser_email' "${TMP_DEC}")"
OSS_POCKETBASE_SUPERUSER_PASSWORD="$(yq -r '.apps.oss.pocketbase_superuser_password' "${TMP_DEC}")"
MIMIFIT_GARAGE_ACCESS_KEY_ID="$(yq -r '.apps.mimifit.garage_access_key_id // .apps.memos.garage_access_key_id' "${TMP_DEC}")"
MIMIFIT_GARAGE_SECRET_ACCESS_KEY="$(yq -r '.apps.mimifit.garage_secret_access_key // .apps.memos.garage_secret_access_key' "${TMP_DEC}")"
MIMIFIT_RESOLVER_BEARER_TOKEN="$(yq -r '.apps.mimifit.resolver_bearer_token // .apps.garage.admin_token' "${TMP_DEC}")"
GITEA_LARGE_RUNNER_REGISTRATION_TOKEN="$(yq -r '.runners.gitea_large_runner.registration_token // ""' "${TMP_DEC}")"
DASHBOARD_SECRET_ENCRYPTION_KEY="$(yq -r '.apps.dashboard.secret_encryption_key // ""' "${TMP_DEC}")"

for v in GARAGE_THUMBNAIL_WORKER_ACCESS_KEY_ID GARAGE_THUMBNAIL_WORKER_SECRET_ACCESS_KEY J12Z_ASSETS_GARAGE_BUCKET J12Z_ASSETS_GARAGE_ACCESS_KEY_ID J12Z_ASSETS_GARAGE_SECRET_ACCESS_KEY GITEA_LARGE_RUNNER_REGISTRATION_TOKEN DASHBOARD_SECRET_ENCRYPTION_KEY; do
  val="${!v}"
  [[ -n "${val}" && "${val}" != "null" ]] || { echo "[ERROR] missing value: ${v}" >&2; exit 1; }
done

# Twenty secrets
TWENTY_PG_PASSWORD="$(yq -r '.apps.twenty.pg_database_password' "${TMP_DEC}")"
TWENTY_APP_SECRET="$(yq -r '.apps.twenty.app_secret' "${TMP_DEC}")"
TWENTY_GOOGLE_CLIENT_ID="$(yq -r '.apps.twenty.google_client_id' "${TMP_DEC}")"
TWENTY_GOOGLE_CLIENT_SECRET="$(yq -r '.apps.twenty.google_client_secret' "${TMP_DEC}")"
TWENTY_SERVER_URL="$(yq -r '.apps.twenty.server_url' "${TMP_DEC}")"
TWENTY_STORAGE_ACCESS_KEY_ID="$(yq -r '.apps.twenty.storage_access_key_id' "${TMP_DEC}")"
TWENTY_STORAGE_SECRET_ACCESS_KEY="$(yq -r '.apps.twenty.storage_secret_access_key' "${TMP_DEC}")"

python3 - "${MEMOS_ENV_TPL}" "${MEMOS_IMAGE}" > "${MEMOS_ENV_EXPECTED}" <<'PYMEMOSCHECK'
import sys
template = open(sys.argv[1]).read()
print(template.replace("{{MEMOS_IMAGE}}", sys.argv[2]))
PYMEMOSCHECK

python3 - "${INSPIRATION_ENV_TPL}" "${GARAGE_BUCKET}" "${GARAGE_ACCESS_KEY_ID}" "${GARAGE_SECRET_ACCESS_KEY}" "${GEMINI_API_KEY}" "${INSPIRATION_IMAGE}" > "${INSPIRATION_ENV_EXPECTED}" <<'PY'
import sys
template = open(sys.argv[1]).read()
bucket, key_id, secret_key, gemini, image_ref = sys.argv[2:]
result = template.replace("{{GARAGE_BUCKET}}", bucket)
result = result.replace("{{GARAGE_ACCESS_KEY_ID}}", key_id)
result = result.replace("{{GARAGE_SECRET_ACCESS_KEY}}", secret_key)
result = result.replace("{{GEMINI_API_KEY}}", gemini)
result = result.replace("{{INSPIRATION_IMAGE}}", image_ref)
print(result)
PY

python3 - "${MEMOS_ENV_S3_TPL}" "${MEMOS_GARAGE_ACCESS_KEY_ID}" "${MEMOS_GARAGE_SECRET_ACCESS_KEY}" > "${MEMOS_ENV_S3_EXPECTED}" <<'PY'
import sys
template = open(sys.argv[1]).read()
print(template
    .replace("{{MEMOS_GARAGE_ACCESS_KEY_ID}}", sys.argv[2])
    .replace("{{MEMOS_GARAGE_SECRET_ACCESS_KEY}}", sys.argv[3]))
PY

python3 - "${TWENTY_ENV_TPL}" "${TWENTY_PG_PASSWORD}" "${TWENTY_APP_SECRET}" \
  "${TWENTY_GOOGLE_CLIENT_ID}" "${TWENTY_GOOGLE_CLIENT_SECRET}" "${TWENTY_SERVER_URL}" \
  "${TWENTY_STORAGE_ACCESS_KEY_ID}" "${TWENTY_STORAGE_SECRET_ACCESS_KEY}" > "${TWENTY_ENV_EXPECTED}" <<'PYTW'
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

python3 - "${IMAGIA_ENV_TPL}" "${IMAGIA_GARAGE_ACCESS_KEY_ID}" "${IMAGIA_GARAGE_SECRET_ACCESS_KEY}" "${IMAGIA_IMAGE}" > "${IMAGIA_ENV_EXPECTED}" <<'PYIMAGIACHECK'
import sys
template = open(sys.argv[1]).read()
print(template
    .replace("{{IMAGIA_GARAGE_ACCESS_KEY_ID}}", sys.argv[2])
    .replace("{{IMAGIA_GARAGE_SECRET_ACCESS_KEY}}", sys.argv[3])
    .replace("{{IMAGIA_IMAGE}}", sys.argv[4]))
PYIMAGIACHECK

python3 - "${BRAND_ENV_TPL}" "${BRAND_STORAGE_BUCKET}" "${BRAND_STORAGE_ACCESS_KEY_ID}" "${BRAND_STORAGE_SECRET_ACCESS_KEY}" "${BRAND_POCKETBASE_SUPERUSER_EMAIL}" "${BRAND_POCKETBASE_SUPERUSER_PASSWORD}" "${BRAND_IMAGE}" > "${BRAND_ENV_EXPECTED}" <<'PYBRANDCHECK'
import sys
template = open(sys.argv[1]).read()
print(template
    .replace("{{BRAND_STORAGE_BUCKET}}", sys.argv[2])
    .replace("{{BRAND_STORAGE_ACCESS_KEY_ID}}", sys.argv[3])
    .replace("{{BRAND_STORAGE_SECRET_ACCESS_KEY}}", sys.argv[4])
    .replace("{{BRAND_POCKETBASE_SUPERUSER_EMAIL}}", sys.argv[5])
    .replace("{{BRAND_POCKETBASE_SUPERUSER_PASSWORD}}", sys.argv[6])
    .replace("{{BRAND_IMAGE}}", sys.argv[7]))
PYBRANDCHECK

python3 - "${OSS_ENV_TPL}" "${OSS_POCKETBASE_SUPERUSER_EMAIL}" "${OSS_POCKETBASE_SUPERUSER_PASSWORD}" "${OSS_IMAGE}" > "${OSS_ENV_EXPECTED}" <<'PYOSSCHECK'
import sys
template = open(sys.argv[1]).read()
print(template
    .replace("{{OSS_POCKETBASE_SUPERUSER_EMAIL}}", sys.argv[2])
    .replace("{{OSS_POCKETBASE_SUPERUSER_PASSWORD}}", sys.argv[3])
    .replace("{{OSS_IMAGE}}", sys.argv[4]))
PYOSSCHECK

python3 - "${CONTENT_ENV_TPL}" "${CONTENT_IMAGE}" > "${CONTENT_ENV_EXPECTED}" <<'PYCONTENTCHECK'
import sys
template = open(sys.argv[1]).read()
print(template.replace("{{CONTENT_IMAGE}}", sys.argv[2]))
PYCONTENTCHECK

python3 - "${GARAGE_THUMBNAIL_WORKER_ENV_EXPECTED}" "${GARAGE_THUMBNAIL_WORKER_ACCESS_KEY_ID}" "${GARAGE_THUMBNAIL_WORKER_SECRET_ACCESS_KEY}" <<'PYTHUMBENV'
import shlex, sys
out, key_id, secret_key = sys.argv[1:]
with open(out, "w", encoding="utf-8") as fh:
    fh.write(f"S3_ACCESS_KEY_ID={shlex.quote(key_id)}\n")
    fh.write(f"S3_SECRET_ACCESS_KEY={shlex.quote(secret_key)}\n")
PYTHUMBENV

python3 - "${GARAGE_CONFIG_TPL}"  "${GARAGE_RPC_SECRET}" "${GARAGE_ADMIN_TOKEN}" "${GARAGE_METRICS_TOKEN}" > "${GARAGE_CONFIG_EXPECTED}" <<'PY'
import sys
template = open(sys.argv[1]).read()
rpc, admin, metrics = sys.argv[2:]
result = template.replace("{{RPC_SECRET}}", rpc)
result = result.replace("{{ADMIN_TOKEN}}", admin)
result = result.replace("{{METRICS_TOKEN}}", metrics)
print(result)
PY

python3 - "${MIMIFIT_RESOLVER_ENV_TPL}" "${MIMIFIT_GARAGE_ACCESS_KEY_ID}" "${MIMIFIT_GARAGE_SECRET_ACCESS_KEY}" "${MIMIFIT_RESOLVER_BEARER_TOKEN}" > "${MIMIFIT_RESOLVER_ENV_EXPECTED}" <<'PYMIMI'
import sys
template = open(sys.argv[1]).read()
print(template
    .replace("{{MIMIFIT_GARAGE_ACCESS_KEY_ID}}", sys.argv[2])
    .replace("{{MIMIFIT_GARAGE_SECRET_ACCESS_KEY}}", sys.argv[3])
    .replace("{{MIMIFIT_RESOLVER_BEARER_TOKEN}}", sys.argv[4]))
PYMIMI

python3 - "${GITEA_LARGE_RUNNER_ENV_TPL}" "${GITEA_LARGE_RUNNER_ENV_EXPECTED}" 3<<<"${GITEA_LARGE_RUNNER_REGISTRATION_TOKEN}" <<'PYRUNNERCHECK'
import sys
from pathlib import Path

template = Path(sys.argv[1]).read_text()
out = Path(sys.argv[2])
token = Path("/dev/fd/3").read_text().rstrip("\n")
result = template.replace("CHANGE_ME_RENDERED_BY_SOPS", token)
if "CHANGE_ME" in result:
    raise SystemExit("runner env still contains placeholder")
out.write_text(result)
PYRUNNERCHECK

python3 - "${DASHBOARD_ENV_TPL}" "${DASHBOARD_ENV_EXPECTED}" "${DASHBOARD_SECRET_ENCRYPTION_KEY}" "${DASHBOARD_IMAGE}" <<'PYDASHCHECK'
import sys
from pathlib import Path

template = Path(sys.argv[1]).read_text()
out = Path(sys.argv[2])
secret, image_ref = sys.argv[3:]
result = template.replace("{{DASHBOARD_SECRET_ENCRYPTION_KEY}}", secret)
result = result.replace("{{DASHBOARD_IMAGE}}", image_ref)
if "{{" in result or "}}" in result:
    raise SystemExit("dashboard env still contains placeholder")
out.write_text(result)
PYDASHCHECK

python3 - "${DOCUMENTS_ENV_TPL}" "${DOCUMENTS_ENV_EXPECTED}" "${DOCUMENTS_IMAGE}" <<'PYDOCUMENTSCHECK'
import sys
from pathlib import Path

template = Path(sys.argv[1]).read_text()
out = Path(sys.argv[2])
image_ref = sys.argv[3]
result = template.replace("{{DOCUMENTS_IMAGE}}", image_ref)
if "{{" in result or "}}" in result:
    raise SystemExit("documents env still contains placeholder")
out.write_text(result)
PYDOCUMENTSCHECK

echo "[INFO] Remote checks on ${SSH_HOST}"
ssh "${SSH_HOST}" "test -d /root/runners/gitea-large-runner/data && echo '[OK] gitea large runner data dir exists'"
ssh "${SSH_HOST}" "test -f /root/runners/gitea-large-runner/runner.env && echo '[OK] gitea large runner env exists'"
ssh "${SSH_HOST}" "mode=\$(stat -c '%a' /root/runners/gitea-large-runner/runner.env); test \"\$mode\" = 400 && echo '[OK] gitea large runner env mode 0400'"
ssh "${SSH_HOST}" "grep -q '^GITEA_RUNNER_REGISTRATION_TOKEN=' /root/runners/gitea-large-runner/runner.env && ! grep -q CHANGE_ME /root/runners/gitea-large-runner/runner.env && echo '[OK] gitea large runner env rendered'"
ssh "${SSH_HOST}" "test -S /run/podman/podman.sock && echo '[OK] podman socket active for runner'"
ssh "${SSH_HOST}" "/root/runners/gitea-large-runner/prepare-podman-api.sh --require-podman-socket >/dev/null && echo '[OK] docker-compatible socket preflight'"
ssh "${SSH_HOST}" "test -S /var/run/docker.sock -o -L /var/run/docker.sock && echo '[OK] docker-compatible socket path exists'"
ssh "${SSH_HOST}" "for unit in podman-api-large-runner.service podman-gitea-large-runner.service; do systemctl list-unit-files \"\$unit\" --no-legend | awk '{print \$1}' | grep -qx \"\$unit\" || { echo \"[ERROR] missing gitea large runner unit: \$unit\"; exit 1; }; done; echo '[OK] gitea large runner systemd units installed'"
ssh "${SSH_HOST}" "stale=\$(podman ps -a --format '{{.Names}} {{.Status}}' | awk '\$1 ~ /^GITEA-ACTIONS-/ && \$0 !~ / Up / { print }'); if [ -n \"\$stale\" ]; then echo '[ERROR] stale non-running Gitea Actions containers found:'; printf '%s\n' \"\$stale\"; exit 1; else echo '[OK] no stale non-running Gitea Actions containers'; fi"
ssh "${SSH_HOST}" "test -f /etc/systemd/logind.conf.d/10-server-no-suspend.conf && echo '[OK] logind no-suspend drop-in installed'"
ssh "${SSH_HOST}" "systemd-analyze cat-config systemd/logind.conf | grep -Eq '^HandleSuspendKey=ignore$' && echo '[OK] logind ignores suspend key'"
ssh "${SSH_HOST}" "systemd-analyze cat-config systemd/logind.conf | grep -Eq '^HandleLidSwitch=ignore$' && echo '[OK] logind ignores lid switch'"
ssh "${SSH_HOST}" "systemd-analyze cat-config systemd/logind.conf | grep -Eq '^IdleAction=ignore$' && echo '[OK] logind ignores idle action'"
ssh "${SSH_HOST}" "for unit in sleep.target suspend.target hibernate.target hybrid-sleep.target; do systemctl is-enabled \"\$unit\" 2>/dev/null | grep -q '^masked$' || { echo \"[ERROR] \$unit is not masked\"; exit 1; }; done; echo '[OK] sleep/suspend targets masked'"
ssh "${SSH_HOST}" "/root/runners/gitea-large-runner/check-buildkit-resource-limits.sh"
ssh "${SSH_HOST}" "proxmox-backup-manager datastore list >/dev/null && echo '[OK] datastore list'"
ssh "${SSH_HOST}" "crontab -l | grep '/root/sync-capsule.sh' >/dev/null && echo '[OK] cron line present'"
ssh "${SSH_HOST}" 'if ! command -v flock >/dev/null 2>&1; then echo "[ERROR] flock missing on poppy"; exit 1; fi; if ! command -v timeout >/dev/null 2>&1; then echo "[ERROR] timeout missing on poppy"; exit 1; fi; echo "[OK] sync-capsule prerequisites present"'
ssh "${SSH_HOST}" "DEST_SUBPATH='${DEST_SUBPATH}' bash -s" <<'REMOTE_SYNC_CHECK'
set -euo pipefail
pattern="rclone sync /backup-disk gdrive_capsule:${DEST_SUBPATH}"
procs="$(ps -eo pid=,etimes=,cmd= | awk -v pat="${pattern}" 'index($0, pat) {print}')"
count="$(printf "%s\n" "${procs}" | sed '/^$/d' | wc -l)"
if [ "${count}" -gt 1 ]; then
  echo "[ERROR] overlapping rclone sync processes for ${pattern}:"
  printf "%s\n" "${procs}"
  exit 1
fi
old="$(printf "%s\n" "${procs}" | awk '$2 > 72000 {print}')"
if [ -n "${old}" ]; then
  echo "[ERROR] stale rclone sync process older than 20h for ${pattern}:"
  printf "%s\n" "${old}"
  exit 1
fi
echo "[OK] no overlapping/stale rclone sync process for ${pattern}"
REMOTE_SYNC_CHECK
ssh "${SSH_HOST}" "systemctl is-enabled memos.service >/dev/null && echo '[OK] memos.service enabled'"
ssh "${SSH_HOST}" "podman network exists memos_default && echo '[OK] podman network memos_default exists'"
ssh "${SSH_HOST}" "podman network exists garage_default && echo '[OK] podman network garage_default exists'"
ssh "${SSH_HOST}" "systemctl is-enabled inspiration.service >/dev/null && echo '[OK] inspiration.service enabled'"
ssh "${SSH_HOST}" "if systemctl list-unit-files vikunja.service vikunja-restic-backup.timer vikunja-backup.timer --no-legend 2>/dev/null | grep -q .; then echo '[ERROR] Vikunja units still installed'; exit 1; else echo '[OK] Vikunja units purged'; fi"
ssh "${SSH_HOST}" "if podman ps -a --format '{{.Names}}' | grep -q '^vikunja$'; then echo '[ERROR] Vikunja container still exists'; exit 1; else echo '[OK] Vikunja container purged'; fi"
ssh "${SSH_HOST}" "if [ -e /root/apps/vikunja ]; then echo '[ERROR] /root/apps/vikunja still exists'; exit 1; else echo '[OK] /root/apps/vikunja purged'; fi"
ssh "${SSH_HOST}" "if rclone lsd gdrive_capsule: | awk '{print \$NF}' | grep -qx vikunja; then echo '[ERROR] gdrive_capsule:vikunja still exists'; exit 1; else echo '[OK] gdrive_capsule:vikunja purged'; fi"
ssh "${SSH_HOST}" "podman ps --format '{{.Names}}' | grep -q '^memos$' && echo '[OK] memos podman running' || echo '[WARN] memos not in podman'"
ssh "${SSH_HOST}" "podman inspect memos --format '{{.ImageName}} {{.Image}}' 2>/dev/null | grep -q 'sha256:${MEMOS_IMAGE_DIGEST}' && echo '[OK] memos running image digest matches release.conf'"
ssh "${SSH_HOST}" "podman ps --format '{{.Names}}' | grep -q '^inspiration-app$' && echo '[OK] inspiration podman running' || echo '[WARN] inspiration not in podman'"
ssh "${SSH_HOST}" "podman inspect inspiration-app --format '{{.ImageName}} {{.Image}}' 2>/dev/null | grep -q 'sha256:${INSPIRATION_IMAGE_DIGEST}' && echo '[OK] inspiration running image digest matches release.conf'"
ssh "${SSH_HOST}" "curl -fsS http://127.0.0.1:3007/ >/dev/null && echo '[OK] inspiration local HTTP 3007'"
ssh "${SSH_HOST}" "curl -fsS http://127.0.0.1:9100/metrics >/dev/null && echo '[OK] node exporter endpoint local'"
ssh "${SSH_HOST}" "if systemctl is-enabled memos-backup.timer >/dev/null 2>&1; then echo '[WARN] memos-backup.timer still enabled (legacy)'; else echo '[OK] memos-backup.timer disabled (legacy)'; fi"
ssh "${SSH_HOST}" "if systemctl is-enabled memos-s3-backup.timer >/dev/null 2>&1; then echo '[WARN] memos-s3-backup.timer still enabled (legacy)'; else echo '[OK] memos-s3-backup.timer disabled (legacy)'; fi"
ssh "${SSH_HOST}" "systemctl is-enabled garage.service >/dev/null && echo '[OK] garage.service enabled'"
ssh "${SSH_HOST}" "podman ps --format '{{.Names}}' | grep -q '^garage$' && echo '[OK] garage podman running' || echo '[WARN] garage not in podman'"
ssh "${SSH_HOST}" "podman ps --format '{{.Names}}' | grep -q '^garage-thumbnail-worker$' && echo '[OK] garage-thumbnail-worker podman running' || { echo '[ERROR] garage-thumbnail-worker not in podman'; exit 1; }"
ssh "${SSH_HOST}" "tailscale serve status --json | jq -e '.Services[\"svc:s3\"].Web[\"host.tailnet.example:443\"].Handlers[\"/\"].Proxy == \"http://127.0.0.1:3900\"' >/dev/null && echo '[OK] svc:s3 -> 127.0.0.1:3900'"
ssh "${SSH_HOST}" "tailscale serve status --json | jq -e '.Services[\"svc:brand-assets\"].Web[\"host.tailnet.example:443\"].Handlers[\"/\"].Proxy == \"http://127.0.0.1:3902\"' >/dev/null && echo '[OK] svc:brand-assets -> 127.0.0.1:3902'"
ssh "${SSH_HOST}" "tailscale serve status --json | jq -e '.Services[\"svc:j12z-assets\"].Web[\"host.tailnet.example:443\"].Handlers[\"/\"].Proxy == \"http://127.0.0.1:3902\"' >/dev/null && echo '[OK] svc:j12z-assets -> 127.0.0.1:3902'"
ssh "${SSH_HOST}" "podman exec garage /garage bucket list 2>/dev/null | awk '{print \$NF}' | grep -qx 'j12z-assets' && echo '[OK] j12z-assets bucket exists'"
ssh "${SSH_HOST}" "podman exec garage /garage key info j12z-assets-app >/dev/null 2>&1 && echo '[OK] j12z-assets-app key exists'"
ssh "${SSH_HOST}" "podman exec garage /garage bucket info j12z-assets >/dev/null 2>&1 && echo '[OK] j12z-assets bucket info readable (website access configured by bootstrap)'"
ssh "${SSH_HOST}" "podman exec garage /garage bucket list 2>/dev/null | awk '{print \$NF}' | grep -qx 'stt-models' && echo '[OK] stt-models bucket exists'"
ssh "${SSH_HOST}" "podman exec garage /garage key info stt-models-app >/dev/null 2>&1 && echo '[OK] stt-models-app key exists'"
ssh "${SSH_HOST}" "podman exec garage /garage bucket info stt-models >/dev/null 2>&1 && echo '[OK] stt-models bucket info readable'"
ssh "${SSH_HOST}" "systemctl is-enabled garage-restic-backup.timer >/dev/null && echo '[OK] garage-restic-backup.timer covers j12z-assets and stt-models via /root/apps/garage/data'"
ssh "${SSH_HOST}" "podman exec garage-thumbnail-worker env | grep -q '^GARAGE_THUMBNAIL_BUCKETS=.*j12z-assets' && echo '[OK] thumbnail worker includes j12z-assets'"
ssh "${SSH_HOST}" "tailscale serve status --json | jq -e '.Services[\"svc:brand\"].Web[\"host.tailnet.example:443\"].Handlers[\"/\"].Proxy == \"http://127.0.0.1:3009\"' >/dev/null && echo '[OK] svc:brand -> 127.0.0.1:3009'"
ssh "${SSH_HOST}" "systemctl is-enabled twenty.service >/dev/null && echo '[OK] twenty.service enabled'"
ssh "${SSH_HOST}" "podman ps --format '{{.Names}}' | grep -q '^twenty-server$' && echo '[OK] twenty podman running' || echo '[WARN] twenty not in podman'"
ssh "${SSH_HOST}" "if systemctl is-enabled twenty-backup.timer >/dev/null 2>&1; then echo '[WARN] twenty-backup.timer still enabled (legacy)'; else echo '[OK] twenty-backup.timer disabled (legacy)'; fi"
ssh "${SSH_HOST}" "systemctl is-enabled mimifit-signed-url-resolver.service >/dev/null && echo '[OK] mimifit-signed-url-resolver.service enabled'"
ssh "${SSH_HOST}" "systemctl is-active mimifit-signed-url-resolver.service >/dev/null && echo '[OK] mimifit-signed-url-resolver.service active'"
ssh "${SSH_HOST}" "podman ps --format '{{.Names}}' | grep -q '^mimifit-signed-url-resolver$' && echo '[OK] mimifit resolver podman running' || { echo '[ERROR] mimifit resolver not in podman'; exit 1; }"
ssh "${SSH_HOST}" "curl -fsS http://127.0.0.1:8787/health >/dev/null && echo '[OK] mimifit resolver health local'"
ssh "${SSH_HOST}" "grep -q '^S3_ENDPOINT=https://host.tailnet.example$' /root/apps/mimifit-signed-url-resolver/.env && echo '[OK] mimifit resolver S3 endpoint canonical'"
ssh "${SSH_HOST}" "grep -q '^S3_BUCKET=mimifit-media$' /root/apps/mimifit-signed-url-resolver/.env && echo '[OK] mimifit resolver bucket mimifit-media'"
ssh "${SSH_HOST}" "podman exec garage /garage bucket list 2>/dev/null | grep -q 'mimifit-media' && echo '[OK] mimifit-media bucket exists'"
ssh "${SSH_HOST}" "if systemctl list-unit-files prompt-lib-img.service --no-legend 2>/dev/null | grep -q .; then echo '[ERROR] prompt-lib-img.service still installed after legacy purge'; exit 1; else echo '[OK] prompt-lib-img.service purged'; fi"
ssh "${SSH_HOST}" "if podman ps -a --format '{{.Names}}' | grep -q '^prompt-lib-img$'; then echo '[ERROR] prompt-lib-img podman container still exists after legacy purge'; exit 1; else echo '[OK] prompt-lib-img podman container purged'; fi"
ssh "${SSH_HOST}" "if [ -e /root/apps/prompt-lib-img ]; then echo '[ERROR] /root/apps/prompt-lib-img still exists after legacy purge'; exit 1; else echo '[OK] /root/apps/prompt-lib-img purged'; fi"
ssh "${SSH_HOST}" "systemctl is-enabled imagia.service >/dev/null && echo '[OK] imagia.service enabled'"
ssh "${SSH_HOST}" "podman ps --format '{{.Names}}' | grep -q '^imagia$' && echo '[OK] imagia podman running' || { echo '[ERROR] imagia not in podman'; exit 1; }"
ssh "${SSH_HOST}" "podman inspect imagia --format '{{.ImageName}} {{.Image}}' 2>/dev/null | grep -q 'sha256:${IMAGIA_IMAGE_DIGEST}' && echo '[OK] imagia running image digest matches release.conf'"
ssh "${SSH_HOST}" "systemctl is-enabled brand.service >/dev/null && echo '[OK] brand.service enabled'"
ssh "${SSH_HOST}" "podman ps --format '{{.Names}}' | grep -q '^brand-app$' && echo '[OK] brand-app podman running' || { echo '[ERROR] brand-app not in podman'; exit 1; }"
ssh "${SSH_HOST}" "podman ps --format '{{.Names}}' | grep -q '^brand-pocketbase$' && echo '[OK] brand-pocketbase podman running' || { echo '[ERROR] brand-pocketbase not in podman'; exit 1; }"
ssh "${SSH_HOST}" "podman inspect brand-app --format '{{.ImageName}} {{.Image}}' 2>/dev/null | grep -q 'sha256:${BRAND_IMAGE_DIGEST}' && echo '[OK] brand running image digest matches release.conf'"
ssh "${SSH_HOST}" "curl -fsS http://127.0.0.1:3009/api/health >/dev/null && echo '[OK] brand app health local 3009'"
ssh "${SSH_HOST}" "curl -fsS http://127.0.0.1:3009/pb/api/health >/dev/null && echo '[OK] brand PocketBase proxy health local 3009'"
curl -m 12 -fsS https://host.tailnet.example/api/health >/dev/null && echo '[OK] brand HTTPS health via Tailscale'
ssh "${SSH_HOST}" "systemctl is-enabled oss.service >/dev/null && echo '[OK] oss.service enabled'"
ssh "${SSH_HOST}" "podman ps --format '{{.Names}}' | grep -q '^oss$' && echo '[OK] oss podman running' || { echo '[ERROR] oss not in podman'; exit 1; }"
ssh "${SSH_HOST}" "podman ps --format '{{.Names}}' | grep -q '^oss-ops$' && echo '[OK] oss-ops podman running' || { echo '[ERROR] oss-ops not in podman'; exit 1; }"
ssh "${SSH_HOST}" "podman inspect oss --format '{{.ImageName}} {{.Image}}' 2>/dev/null | grep -q 'sha256:${OSS_IMAGE_DIGEST}' && echo '[OK] oss running image digest matches release.conf'"
ssh "${SSH_HOST}" "podman inspect oss-ops --format '{{.ImageName}} {{.Image}}' 2>/dev/null | grep -q 'sha256:${OSS_IMAGE_DIGEST}' && echo '[OK] oss-ops running image digest matches release.conf'"
ssh "${SSH_HOST}" "curl -fsS http://127.0.0.1:3010/api/health >/dev/null && echo '[OK] oss local health 3010'"
ssh "${SSH_HOST}" "curl -fsS http://127.0.0.1:8788/health | jq -e '.ok == true and .service == \"oss-observatory-aster-ops\"' >/dev/null && echo '[OK] oss ops bridge local health 8788'"
ssh "${SSH_HOST}" "curl -fsS 'http://127.0.0.1:3010/api/collections/items/records?perPage=1' | jq -e '.totalItems >= 8800' >/dev/null && echo '[OK] oss production dataset loaded (>=8800 items)'"
ssh "${SSH_HOST}" "curl -fsS http://127.0.0.1:8788/aster/status | jq -e '.ok == true and (.status.done >= 8800) and (.status.errors == 0)' >/dev/null && echo '[OK] oss Aster status healthy'"
ssh "${SSH_HOST}" "curl -sS -X POST http://127.0.0.1:8788/forbidden-command | jq -e '.ok == false and .error == \"not_found\"' >/dev/null && echo '[OK] oss ops bridge rejects forbidden route'"
ssh "${SSH_HOST}" "tailscale serve status --json | jq -e '.Services[\"svc:oss\"].Web[\"host.tailnet.example:443\"].Handlers[\"/\"].Proxy == \"http://127.0.0.1:3010\"' >/dev/null && echo '[OK] svc:oss -> 127.0.0.1:3010'"
ssh "${SSH_HOST}" "tailscale serve status --json | jq -e '.Services[\"svc:oss-ops\"].Web[\"host.tailnet.example:443\"].Handlers[\"/\"].Proxy == \"http://127.0.0.1:8788\"' >/dev/null && echo '[OK] svc:oss-ops -> 127.0.0.1:8788'"
curl -m 12 -fsS https://host.tailnet.example/api/health >/dev/null && echo '[OK] oss HTTPS health via Tailscale'
curl -m 12 -fsS https://host.tailnet.example/health | jq -e '.ok == true' >/dev/null && echo '[OK] oss ops HTTPS health via Tailscale'
ssh "${SSH_HOST}" "systemctl is-enabled content.service >/dev/null && echo '[OK] content.service enabled'"
ssh "${SSH_HOST}" "systemctl is-active content.service >/dev/null && echo '[OK] content.service active'"
ssh "${SSH_HOST}" "podman ps --format '{{.Names}}' | grep -q '^content$' && echo '[OK] content podman running' || { echo '[ERROR] content not in podman'; exit 1; }"
ssh "${SSH_HOST}" "podman inspect content --format '{{.ImageName}} {{.Image}}' 2>/dev/null | grep -q 'sha256:${CONTENT_IMAGE_DIGEST}' && echo '[OK] content running image digest matches release.conf'"
ssh "${SSH_HOST}" "test -d /root/apps/content/knowledge/.git && echo '[OK] content full Git checkout exists'"
ssh "${SSH_HOST}" "test -f /root/apps/content/serve-root/index.md && echo '[OK] content filtered serve-root exists'"
ssh "${SSH_HOST}" "for p in AGENTS.md justfile requirements.txt exports scripts tests contracts schemas .venv __pycache__; do if [ -e \"/root/apps/content/serve-root/\$p\" ]; then echo \"[ERROR] content technical path leaked into serve-root: \$p\"; exit 1; fi; done; echo '[OK] content serve-root excludes .kiwiignore-filtered repo files'"
ssh "${SSH_HOST}" "for p in index.md README.md SCHEMA.md audiences brand campaigns content decisions events offers pages templates topics; do if [ ! -e \"/root/apps/content/serve-root/\$p\" ]; then echo \"[ERROR] content serve-root missing editorial path: \$p\"; exit 1; fi; done; echo '[OK] content serve-root includes editorial paths'"
ssh "${SSH_HOST}" "podman inspect content --format '{{range .Mounts}}{{println .Source \"->\" .Destination}}{{end}}' | grep -q '/root/apps/content/serve-root -> /data/knowledge' && echo '[OK] content container serves filtered root'"
ssh "${SSH_HOST}" "systemctl is-enabled dashboard.service >/dev/null && echo '[OK] dashboard.service enabled'"
ssh "${SSH_HOST}" "systemctl is-active dashboard.service >/dev/null && echo '[OK] dashboard.service active'"
ssh "${SSH_HOST}" "podman ps --format '{{.Names}}' | grep -q '^dashboard$' && echo '[OK] dashboard podman running' || { echo '[ERROR] dashboard not in podman'; exit 1; }"
ssh "${SSH_HOST}" "podman inspect dashboard --format '{{.ImageName}} {{.Image}}' 2>/dev/null | grep -q 'sha256:${DASHBOARD_IMAGE_DIGEST}' && echo '[OK] dashboard running image digest matches release.conf'"
ssh "${SSH_HOST}" "podman inspect dashboard --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' 2>/dev/null | grep -q '^healthy$' && echo '[OK] dashboard container health healthy'"
ssh "${SSH_HOST}" "curl -fsS http://127.0.0.1:3012/api/health/live >/dev/null && echo '[OK] dashboard local health 3012'"
ssh "${SSH_HOST}" "tailscale serve status --json | jq -e '.Services[\"svc:dashboard\"].TCP[\"443\"].TCPForward == \"127.0.0.1:3012\" and .Services[\"svc:dashboard\"].TCP[\"443\"].TerminateTLS == \"host.tailnet.example\"' >/dev/null && echo '[OK] svc:dashboard tls-terminated-tcp -> 127.0.0.1:3012'"
curl -m 12 -fsS https://host.tailnet.example/api/health/live >/dev/null && echo '[OK] dashboard HTTPS health via Tailscale'
ssh "${SSH_HOST}" "podman inspect dashboard --format '{{range .Mounts}}{{println .Source \"->\" .Destination}}{{end}}' | grep -q '/root/apps/dashboard/appdata -> /appdata' && echo '[OK] dashboard appdata mounted'"
if [[ "${DOCUMENTS_IMAGE_ACTIVATION_READY}" -eq 1 ]]; then
  ssh "${SSH_HOST}" "systemctl is-enabled documents.service >/dev/null && echo '[OK] documents.service enabled'"
  ssh "${SSH_HOST}" "systemctl is-active documents.service >/dev/null && echo '[OK] documents.service active'"
  ssh "${SSH_HOST}" "podman ps --format '{{.Names}}' | grep -q '^documents$' && echo '[OK] documents podman running' || { echo '[ERROR] documents not in podman'; exit 1; }"
  ssh "${SSH_HOST}" "podman inspect documents --format '{{.ImageName}} {{.Image}}' 2>/dev/null | grep -q 'sha256:${DOCUMENTS_IMAGE_DIGEST}' && echo '[OK] documents running image digest matches release.conf'"
  ssh "${SSH_HOST}" "curl -fsS http://127.0.0.1:3013/api/health | jq -e '.ok == true and .service == \"documents\"' >/dev/null && echo '[OK] documents local health 3013'"
  ssh "${SSH_HOST}" "tailscale serve status --json | jq -e '.Services[\"svc:documents\"].Web[\"host.tailnet.example:443\"].Handlers[\"/\"].Proxy == \"http://127.0.0.1:3013\"' >/dev/null && echo '[OK] svc:documents -> 127.0.0.1:3013'"
  curl -m 12 -fsS https://host.tailnet.example/api/health | jq -e '.ok == true and .service == "documents"' >/dev/null && echo '[OK] documents HTTPS health via Tailscale'
else
  ssh "${SSH_HOST}" "if systemctl is-enabled documents.service >/dev/null 2>&1; then echo '[ERROR] documents.service enabled while DOCUMENTS_IMAGE is bootstrap'; exit 1; else echo '[OK] documents.service not enabled while image is bootstrap'; fi"
  ssh "${SSH_HOST}" "if systemctl is-active documents.service >/dev/null 2>&1; then echo '[ERROR] documents.service active while DOCUMENTS_IMAGE is bootstrap'; exit 1; else echo '[OK] documents.service not active while image is bootstrap'; fi"
fi
ssh "${SSH_HOST}" "test -d /root/apps/documents/generated && echo '[OK] documents generated artifacts dir exists'"
ssh "${SSH_HOST}" "test ! -e /etc/systemd/system/programs.service && ! systemctl status programs.service >/dev/null 2>&1 && echo '[OK] legacy programs.service removed and not startable'"
ssh "${SSH_HOST}" "test ! -e /root/apps/programs && echo '[OK] legacy /root/apps/programs archived or removed'"
ssh "${SSH_HOST}" 'legacy_count=$(find /root/.bak -path "*/root__apps__programs.dir-bak-*/generated/*/metadata.json" 2>/dev/null | wc -l); documents_count=$(find /root/apps/documents/generated -mindepth 2 -maxdepth 2 -name metadata.json 2>/dev/null | wc -l); if [ "$legacy_count" -eq 0 ] || [ "$documents_count" -ge "$legacy_count" ]; then echo "[OK] documents generated artifacts include migrated legacy metadata (${documents_count}/${legacy_count})"; else echo "[ERROR] documents generated artifacts missing migrated legacy metadata (${documents_count}/${legacy_count})"; exit 1; fi'
ssh "${SSH_HOST}" "curl -fsS http://127.0.0.1:3011/api/kiwi/tree | jq -e '([.children[].name] | (index(\"index.md\") != null) and (index(\"content\") != null) and (index(\"offers\") != null) and (index(\"justfile\") == null) and (index(\"requirements.txt\") == null) and (index(\"scripts\") == null) and (index(\"tests\") == null) and (index(\"contracts\") == null) and (index(\"schemas\") == null))' >/dev/null && echo '[OK] content local tree is filtered'"
ssh "${SSH_HOST}" "curl -fsS 'http://127.0.0.1:3011/api/kiwi/file?path=index.md' >/dev/null && echo '[OK] content local index.md 3011'"
ssh "${SSH_HOST}" "systemctl is-enabled content-publish.timer >/dev/null && echo '[OK] content-publish.timer enabled'"
ssh "${SSH_HOST}" "systemctl is-active content-publish.timer >/dev/null && echo '[OK] content-publish.timer active'"
ssh "${SSH_HOST}" "/root/apps/content/scripts/content-publish-status.sh | jq -e '.ok == true and .published == true and .service_active == true and .local_tree_ok == true' >/dev/null && echo '[OK] content publish status JSON healthy'"
ssh "${SSH_HOST}" "tailscale serve status --json | jq -e '.Services[\"svc:content\"].Web[\"host.tailnet.example:443\"].Handlers[\"/\"].Proxy == \"http://127.0.0.1:3011\"' >/dev/null && echo '[OK] svc:content -> 127.0.0.1:3011'"
curl -m 30 -fsS https://host.tailnet.example/api/kiwi/tree | jq -e '([.children[].name] | (index("index.md") != null) and (index("content") != null) and (index("offers") != null) and (index("justfile") == null) and (index("requirements.txt") == null) and (index("scripts") == null) and (index("tests") == null) and (index("contracts") == null) and (index("schemas") == null))' >/dev/null && echo '[OK] content HTTPS tree filtered via Tailscale'
curl -m 12 -fsS 'https://host.tailnet.example/api/kiwi/file?path=index.md' >/dev/null && echo '[OK] content HTTPS index.md via Tailscale'
ssh "${SSH_HOST}" "systemctl is-enabled inspiration-restic-backup.timer >/dev/null && echo '[OK] inspiration-restic-backup.timer enabled'"
ssh "${SSH_HOST}" "systemctl is-active inspiration-restic-backup.timer >/dev/null && echo '[OK] inspiration-restic-backup.timer active'"
ssh "${SSH_HOST}" "if systemctl list-unit-files prompt-lib-img-restic-backup.timer --no-legend 2>/dev/null | grep -q .; then echo '[ERROR] prompt-lib-img-restic-backup.timer still installed after legacy purge'; exit 1; else echo '[OK] prompt-lib-img-restic-backup.timer purged'; fi"
ssh "${SSH_HOST}" "if [ -e /root/apps/restic/prompt-lib-img-restic-backup.sh ]; then echo '[ERROR] prompt-lib-img restic script still exists after legacy purge'; exit 1; else echo '[OK] prompt-lib-img restic script purged'; fi"
ssh "${SSH_HOST}" "if podman exec garage /garage bucket list 2>/dev/null | grep -q 'prompt-lib-img'; then echo '[ERROR] prompt-lib-img Garage bucket still exists after legacy purge'; exit 1; else echo '[OK] prompt-lib-img Garage bucket purged'; fi"
ssh "${SSH_HOST}" "if podman exec garage /garage key list 2>/dev/null | grep -q 'prompt-lib-img-app'; then echo '[ERROR] prompt-lib-img Garage key still exists after legacy purge'; exit 1; else echo '[OK] prompt-lib-img Garage key purged'; fi"
ssh "${SSH_HOST}" "listing=\$(timeout 60 rclone lsd gdrive_capsule:) || { echo '[ERROR] could not list gdrive_capsule root while checking prompt-lib-img purge'; exit 1; }; if printf '%s\n' \"\$listing\" | awk '{print \$NF}' | grep -qx 'prompt-lib-img'; then echo '[ERROR] prompt-lib-img GDrive/Restic repo still exists after legacy purge'; exit 1; else echo '[OK] prompt-lib-img GDrive/Restic repo purged'; fi"
ssh "${SSH_HOST}" "systemctl is-enabled imagia-restic-backup.timer >/dev/null && echo '[OK] imagia-restic-backup.timer enabled'"
ssh "${SSH_HOST}" "systemctl is-active imagia-restic-backup.timer >/dev/null && echo '[OK] imagia-restic-backup.timer active'"
ssh "${SSH_HOST}" "systemctl is-enabled brand-restic-backup.timer >/dev/null && echo '[OK] brand-restic-backup.timer enabled'"
ssh "${SSH_HOST}" "systemctl is-active brand-restic-backup.timer >/dev/null && echo '[OK] brand-restic-backup.timer active'"
ssh "${SSH_HOST}" "systemctl is-enabled oss-restic-backup.timer >/dev/null && echo '[OK] oss-restic-backup.timer enabled'"
ssh "${SSH_HOST}" "systemctl is-active oss-restic-backup.timer >/dev/null && echo '[OK] oss-restic-backup.timer active'"
ssh "${SSH_HOST}" "systemctl is-enabled dashboard-restic-backup.timer >/dev/null && echo '[OK] dashboard-restic-backup.timer enabled'"
ssh "${SSH_HOST}" "systemctl is-active dashboard-restic-backup.timer >/dev/null && echo '[OK] dashboard-restic-backup.timer active'"
ssh "${SSH_HOST}" "test -f /root/apps/restic/dashboard-restic-backup.sh && echo '[OK] dashboard restic backup script installed'"
ssh "${SSH_HOST}" "podman exec garage /garage bucket info brand >/dev/null 2>&1 && echo '[OK] brand Garage bucket exists for asset backup via garage-restic'"
ssh "${SSH_HOST}" "if command -v zpool >/dev/null 2>&1 && zpool list -H -o name 2>/dev/null | grep -q .; then echo '[WARN] ZFS pools detected; ZFS units may be required'; else echo '[OK] no ZFS pool detected'; fi"
ssh "${SSH_HOST}" "if systemctl is-failed systemd-udev-settle.service >/dev/null 2>&1; then echo '[ERROR] systemd-udev-settle.service failed'; exit 1; else echo '[OK] systemd-udev-settle.service not failed'; fi"
ssh "${SSH_HOST}" "if systemctl is-enabled zfs-import-cache.service >/dev/null 2>&1; then echo '[ERROR] zfs-import-cache.service still enabled'; exit 1; else echo '[OK] zfs-import-cache.service disabled or masked'; fi"

# Check memos S3 storage status
MEMOS_STORAGE_TYPE=$(ssh "${SSH_HOST}" "sqlite3 /root/apps/memos/data/memos_prod.db 'SELECT json_extract(value,'\''$.storageType'\'''') FROM system_setting WHERE name = '\''STORAGE'\'';' 2>/dev/null || echo ''")
if [[ "${MEMOS_STORAGE_TYPE}" == "S3" ]]; then
  echo "[OK] memos storage type: S3"
else
  echo "[WARN] memos storage type: ${MEMOS_STORAGE_TYPE:-unknown}"
fi
MEMOS_STORAGE_ENDPOINT=$(ssh "${SSH_HOST}" "sqlite3 /root/apps/memos/data/memos_prod.db 'SELECT json_extract(value,'\''$.s3Config.endpoint'\'') FROM system_setting WHERE name = '\''STORAGE'\'';' 2>/dev/null || echo ''")
if [[ "${MEMOS_STORAGE_ENDPOINT}" == "https://host.tailnet.example" ]]; then
  echo "[OK] memos S3 endpoint: https://host.tailnet.example"
else
  echo "[WARN] memos S3 endpoint: ${MEMOS_STORAGE_ENDPOINT:-unknown}"
fi
ssh "${SSH_HOST}" "EXPECTED_ROOT_FOLDER_ID='${EXPECTED_ROOT_FOLDER_ID}' bash -s" < "${VERIFY_SCRIPT}"

echo "[INFO] Drift check (SoT vs remote files)"
DRIFT=0

DRIFT_MAP=(
  "${REPO_ROOT}/hosts/poppy/apps/memos/compose.yml|/root/apps/memos/compose.yml"
  "${MEMOS_ENV_EXPECTED}|/root/apps/memos/.env"
  "${REPO_ROOT}/hosts/poppy/apps/inspiration/compose.yml|/root/apps/inspiration/compose.yml"
  "${INSPIRATION_ENV_EXPECTED}|/root/apps/inspiration/.env"
  "${INSPIRATION_ENV_EXPECTED}|/root/apps/inspiration/.env.prod"
  "${REPO_ROOT}/hosts/poppy/apps/garage/compose.yml|/root/apps/garage/compose.yml"
  "${GARAGE_THUMBNAIL_WORKER_CONTAINERFILE}|/root/apps/garage/thumbnail-worker/Containerfile"
  "${GARAGE_THUMBNAIL_WORKER}|/root/apps/garage/thumbnail-worker/worker.py"
  "${GARAGE_THUMBNAIL_WORKER_ENV_EXPECTED}|/root/apps/garage/thumbnail-worker/.env"
  "${GARAGE_CONFIG_EXPECTED}|/root/apps/garage/garage-prod.toml"
  "${REPO_ROOT}/hosts/poppy/systemd/memos.service|/etc/systemd/system/memos.service"
  "${REPO_ROOT}/hosts/poppy/systemd/inspiration.service|/etc/systemd/system/inspiration.service"
  "${REPO_ROOT}/hosts/poppy/systemd/garage.service|/etc/systemd/system/garage.service"
  "${REPO_ROOT}/hosts/poppy/systemd/memos-s3-backup.service|/etc/systemd/system/memos-s3-backup.service"
  "${REPO_ROOT}/hosts/poppy/systemd/memos-s3-backup.timer|/etc/systemd/system/memos-s3-backup.timer"
  "${MEMOS_ENV_S3_EXPECTED}|/root/apps/memos/.env.s3"
  "${REPO_ROOT}/hosts/poppy/apps/twenty/compose.yml|/root/apps/twenty/compose.yml"
  "${TWENTY_ENV_EXPECTED}|/root/apps/twenty/.env"
  "${REPO_ROOT}/hosts/poppy/systemd/twenty.service|/etc/systemd/system/twenty.service"
  "${REPO_ROOT}/hosts/poppy/systemd/twenty-backup.service|/etc/systemd/system/twenty-backup.service"
  "${REPO_ROOT}/hosts/poppy/systemd/twenty-backup.timer|/etc/systemd/system/twenty-backup.timer"
  "${REPO_ROOT}/hosts/poppy/apps/mimifit-signed-url-resolver/compose.yml|/root/apps/mimifit-signed-url-resolver/compose.yml"
  "${REPO_ROOT}/hosts/poppy/apps/mimifit-signed-url-resolver/Containerfile|/root/apps/mimifit-signed-url-resolver/Containerfile"
  "${REPO_ROOT}/hosts/poppy/apps/mimifit-signed-url-resolver/package.json|/root/apps/mimifit-signed-url-resolver/package.json"
  "${REPO_ROOT}/hosts/poppy/apps/mimifit-signed-url-resolver/src/index.ts|/root/apps/mimifit-signed-url-resolver/src/index.ts"
  "${MIMIFIT_RESOLVER_ENV_EXPECTED}|/root/apps/mimifit-signed-url-resolver/.env"
  "${REPO_ROOT}/hosts/poppy/systemd/mimifit-signed-url-resolver.service|/etc/systemd/system/mimifit-signed-url-resolver.service"
  "${REPO_ROOT}/hosts/poppy/scripts/restic/restic-restore.sh|/root/apps/restic/restic-restore.sh"
  "${REPO_ROOT}/hosts/poppy/scripts/restic/restic-restore-stack.sh|/root/apps/restic/restic-restore-stack.sh"
  "${REPO_ROOT}/hosts/poppy/scripts/restic/restic-smoke-restore-all.sh|/root/apps/restic/restic-smoke-restore-all.sh"
  "${REPO_ROOT}/hosts/poppy/scripts/restic/imagia-restic-backup.sh|/root/apps/restic/imagia-restic-backup.sh"
  "${REPO_ROOT}/hosts/poppy/scripts/restic/brand-restic-backup.sh|/root/apps/restic/brand-restic-backup.sh"
  "${REPO_ROOT}/hosts/poppy/scripts/restic/oss-restic-backup.sh|/root/apps/restic/oss-restic-backup.sh"
  "${REPO_ROOT}/hosts/poppy/scripts/restic/dashboard-restic-backup.sh|/root/apps/restic/dashboard-restic-backup.sh"
  "${REPO_ROOT}/hosts/poppy/scripts/restic/inspiration-restic-backup.sh|/root/apps/restic/inspiration-restic-backup.sh"
  "${REPO_ROOT}/hosts/poppy/systemd/imagia-restic-backup.service|/etc/systemd/system/imagia-restic-backup.service"
  "${REPO_ROOT}/hosts/poppy/systemd/imagia-restic-backup.timer|/etc/systemd/system/imagia-restic-backup.timer"
  "${REPO_ROOT}/hosts/poppy/systemd/brand-restic-backup.service|/etc/systemd/system/brand-restic-backup.service"
  "${REPO_ROOT}/hosts/poppy/systemd/brand-restic-backup.timer|/etc/systemd/system/brand-restic-backup.timer"
  "${REPO_ROOT}/hosts/poppy/systemd/oss-restic-backup.service|/etc/systemd/system/oss-restic-backup.service"
  "${REPO_ROOT}/hosts/poppy/systemd/oss-restic-backup.timer|/etc/systemd/system/oss-restic-backup.timer"
  "${REPO_ROOT}/hosts/poppy/systemd/dashboard-restic-backup.service|/etc/systemd/system/dashboard-restic-backup.service"
  "${REPO_ROOT}/hosts/poppy/systemd/dashboard-restic-backup.timer|/etc/systemd/system/dashboard-restic-backup.timer"
  "${REPO_ROOT}/hosts/poppy/systemd/inspiration-restic-backup.service|/etc/systemd/system/inspiration-restic-backup.service"
  "${REPO_ROOT}/hosts/poppy/systemd/inspiration-restic-backup.timer|/etc/systemd/system/inspiration-restic-backup.timer"
  "${BRAND_COMPOSE}|/root/apps/brand/compose.yml"
  "${BRAND_ENV_EXPECTED}|/root/apps/brand/.env"
  "${BRAND_SVC}|/etc/systemd/system/brand.service"
  "${OSS_COMPOSE}|/root/apps/oss/compose.yml"
  "${OSS_ENV_EXPECTED}|/root/apps/oss/.env"
  "${OSS_SVC}|/etc/systemd/system/oss.service"
  "${CONTENT_COMPOSE}|/root/apps/content/compose.yml"
  "${CONTENT_ENV_EXPECTED}|/root/apps/content/.env"
  "${CONTENT_KIWI_CONFIG}|/root/apps/content/kiwi-state/config.toml"
  "${CONTENT_SVC}|/etc/systemd/system/content.service"
  "${CONTENT_PUBLISH_ENV_TPL}|/root/apps/content/publish.env.example"
  "${CONTENT_PUBLISH_SCRIPT}|/root/apps/content/scripts/content-pull-publish.sh"
  "${CONTENT_PUBLISH_STATUS_SCRIPT}|/root/apps/content/scripts/content-publish-status.sh"
  "${CONTENT_TRIGGER_PUBLISH_SCRIPT}|/root/apps/content/scripts/content-trigger-publish.sh"
  "${CONTENT_PUBLISH_SVC}|/etc/systemd/system/content-publish.service"
  "${CONTENT_PUBLISH_TMR}|/etc/systemd/system/content-publish.timer"
  "${DOCUMENTS_COMPOSE}|/root/apps/documents/compose.yml"
  "${DOCUMENTS_ENV_EXPECTED}|/root/apps/documents/.env"
  "${DOCUMENTS_SVC}|/etc/systemd/system/documents.service"
  "${DASHBOARD_COMPOSE}|/root/apps/dashboard/compose.yml"
  "${DASHBOARD_ENV_EXPECTED}|/root/apps/dashboard/.env"
  "${DASHBOARD_SVC}|/etc/systemd/system/dashboard.service"
  "${ASTER_TASK_SCRIPT}|/root/apps/oss/ops/infra/hosts/aster/scripts/pi-task-run.sh"
  "${GITEA_LARGE_RUNNER_CONFIG}|/root/runners/gitea-large-runner/data/config.yaml"
  "${GITEA_LARGE_RUNNER_ENV_TPL}|/root/runners/gitea-large-runner/runner.env.template"
  "${GITEA_LARGE_RUNNER_ENV_EXPECTED}|/root/runners/gitea-large-runner/runner.env"
  "${GITEA_LARGE_RUNNER_PREPARE}|/root/runners/gitea-large-runner/prepare-podman-api.sh"
  "${GITEA_LARGE_RUNNER_BUILDKIT_CHECK}|/root/runners/gitea-large-runner/check-buildkit-resource-limits.sh"
  "${GITEA_LARGE_RUNNER_PODMAN_API_SVC}|/etc/systemd/system/podman-api-large-runner.service"
  "${GITEA_LARGE_RUNNER_SVC}|/etc/systemd/system/podman-gitea-large-runner.service"
  "${LOGIND_NO_SUSPEND_CONF}|/etc/systemd/logind.conf.d/10-server-no-suspend.conf"
)

for pair in "${DRIFT_MAP[@]}"; do
  IFS='|' read -r local_file remote_file <<< "${pair}"

  if [[ ! -f "${local_file}" ]]; then
    echo "[DRIFT] local missing: ${local_file}"
    DRIFT=1
    continue
  fi

  expected_hash="$(local_sha256 "${local_file}")"
  remote_hash="$(ssh "${SSH_HOST}" "if [ -f '${remote_file}' ]; then sha256sum '${remote_file}' | cut -d' ' -f1; else echo MISSING; fi")"

  if [[ "${remote_hash}" == "MISSING" ]]; then
    echo "[DRIFT] remote missing: ${remote_file}"
    DRIFT=1
    continue
  fi

  if [[ "${expected_hash}" == "${remote_hash}" ]]; then
    echo "[OK] drift ${remote_file}"
  else
    echo "[DRIFT] ${remote_file}"
    echo "        expected=${expected_hash}"
    echo "        remote  =${remote_hash}"
    DRIFT=1
  fi
done

# Imagia runtime is prepared in phases. Before T12 apply, files may be absent;
# once present, enforce exact drift for compose/env/service.
for pair in \
  "${IMAGIA_COMPOSE}|/root/apps/imagia/compose.yml" \
  "${IMAGIA_ENV_EXPECTED}|/root/apps/imagia/.env" \
  "${IMAGIA_SVC}|/etc/systemd/system/imagia.service"; do
  IFS='|' read -r local_file remote_file <<< "${pair}"
  remote_hash="$(ssh "${SSH_HOST}" "if [ -f '${remote_file}' ]; then sha256sum '${remote_file}' | cut -d' ' -f1; else echo MISSING; fi")"
  if [[ "${remote_hash}" == "MISSING" ]]; then
    echo "[OK] optional drift ${remote_file} not deployed yet"
    continue
  fi
  expected_hash="$(local_sha256 "${local_file}")"
  if [[ "${remote_hash}" == "${expected_hash}" ]]; then
    echo "[OK] drift ${remote_file}"
  else
    echo "[DRIFT] ${remote_file}"
    echo "        expected=${expected_hash}"
    echo "        remote  =${remote_hash}"
    DRIFT=1
  fi
done

if [[ "${DRIFT}" -ne 0 ]]; then
  echo "[ERROR] Drift detected. Re-apply with: just poppy-apply"
  exit 2
fi

echo "[INFO] check completed"
