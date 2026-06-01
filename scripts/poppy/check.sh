#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SECRETS_FILE="${REPO_ROOT}/secrets/poppy.yaml"
VERIFY_SCRIPT="${REPO_ROOT}/hosts/poppy/scripts/verify-drive-target.sh"

VIKUNJA_ENV_TPL="${REPO_ROOT}/hosts/poppy/apps/vikunja/.env.template"
MOODBOARD_ENV_TPL="${REPO_ROOT}/hosts/poppy/apps/moodboard/.env.template"
INSPIRATION_ENV_TPL="${REPO_ROOT}/hosts/poppy/apps/inspiration/.env.template"
MOODBOARD_RELEASE_ENV="${REPO_ROOT}/hosts/poppy/apps/moodboard/release.conf"
INSPIRATION_RELEASE_ENV="${REPO_ROOT}/hosts/poppy/apps/inspiration/release.conf"
GARAGE_CONFIG_TPL="${REPO_ROOT}/hosts/poppy/apps/garage/garage-prod.toml.template"
MEMOS_ENV_S3_TPL="${REPO_ROOT}/hosts/poppy/apps/memos/.env.template.s3"
TWENTY_ENV_TPL="${REPO_ROOT}/hosts/poppy/apps/twenty/.env.template"
PROMPT_LIB_IMG_ENV_TPL="${REPO_ROOT}/hosts/poppy/apps/prompt-lib-img/.env.template"
PROMPT_LIB_IMG_RELEASE_ENV="${REPO_ROOT}/hosts/poppy/apps/prompt-lib-img/release.conf"
IMAGIA_COMPOSE="${REPO_ROOT}/hosts/poppy/apps/imagia/compose.yml"
IMAGIA_ENV_TPL="${REPO_ROOT}/hosts/poppy/apps/imagia/.env.template"
IMAGIA_RELEASE_ENV="${REPO_ROOT}/hosts/poppy/apps/imagia/release.conf"
IMAGIA_SVC="${REPO_ROOT}/hosts/poppy/systemd/imagia.service"
MIMIFIT_RESOLVER_ENV_TPL="${REPO_ROOT}/hosts/poppy/apps/mimifit-signed-url-resolver/.env.template"

command -v sops >/dev/null 2>&1 || { echo "[ERROR] missing sops" >&2; exit 1; }
command -v yq >/dev/null 2>&1 || { echo "[ERROR] missing yq" >&2; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "[ERROR] missing python3" >&2; exit 1; }
[[ -f "${SECRETS_FILE}" ]] || { echo "[ERROR] missing ${SECRETS_FILE}" >&2; exit 1; }
[[ -f "${VERIFY_SCRIPT}" ]] || { echo "[ERROR] missing ${VERIFY_SCRIPT}" >&2; exit 1; }
[[ -f "${VIKUNJA_ENV_TPL}" ]] || { echo "[ERROR] missing ${VIKUNJA_ENV_TPL}" >&2; exit 1; }
[[ -f "${GARAGE_CONFIG_TPL}" ]] || { echo "[ERROR] missing ${GARAGE_CONFIG_TPL}" >&2; exit 1; }
[[ -f "${MOODBOARD_ENV_TPL}" ]] || { echo "[ERROR] missing ${MOODBOARD_ENV_TPL}" >&2; exit 1; }
[[ -f "${INSPIRATION_ENV_TPL}" ]] || { echo "[ERROR] missing ${INSPIRATION_ENV_TPL}" >&2; exit 1; }
[[ -f "${MOODBOARD_RELEASE_ENV}" ]] || { echo "[ERROR] missing ${MOODBOARD_RELEASE_ENV}" >&2; exit 1; }
[[ -f "${INSPIRATION_RELEASE_ENV}" ]] || { echo "[ERROR] missing ${INSPIRATION_RELEASE_ENV}" >&2; exit 1; }
[[ -f "${PROMPT_LIB_IMG_ENV_TPL}" ]] || { echo "[ERROR] missing ${PROMPT_LIB_IMG_ENV_TPL}" >&2; exit 1; }
[[ -f "${PROMPT_LIB_IMG_RELEASE_ENV}" ]] || { echo "[ERROR] missing ${PROMPT_LIB_IMG_RELEASE_ENV}" >&2; exit 1; }
[[ -f "${IMAGIA_COMPOSE}" ]] || { echo "[ERROR] missing ${IMAGIA_COMPOSE}" >&2; exit 1; }
[[ -f "${IMAGIA_ENV_TPL}" ]] || { echo "[ERROR] missing ${IMAGIA_ENV_TPL}" >&2; exit 1; }
[[ -f "${IMAGIA_RELEASE_ENV}" ]] || { echo "[ERROR] missing ${IMAGIA_RELEASE_ENV}" >&2; exit 1; }
[[ -f "${IMAGIA_SVC}" ]] || { echo "[ERROR] missing ${IMAGIA_SVC}" >&2; exit 1; }
[[ -f "${MIMIFIT_RESOLVER_ENV_TPL}" ]] || { echo "[ERROR] missing ${MIMIFIT_RESOLVER_ENV_TPL}" >&2; exit 1; }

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
  echo "[OK] ${name} image pinned by tag+digest"
}

image_digest() {
  local ref="$1"
  printf '%s\n' "${ref##*@sha256:}"
}

umask 077
TMP_DIR="$(mktemp -d)"
TMP_DEC="${TMP_DIR}/poppy.dec.yaml"
VIKUNJA_ENV_EXPECTED="${TMP_DIR}/vikunja.env"
MOODBOARD_ENV_EXPECTED="${TMP_DIR}/moodboard.env"
INSPIRATION_ENV_EXPECTED="${TMP_DIR}/inspiration.env"
GARAGE_CONFIG_EXPECTED="${TMP_DIR}/garage-prod.toml"
MEMOS_ENV_S3_EXPECTED="${TMP_DIR}/memos.env.s3"
TWENTY_ENV_EXPECTED="${TMP_DIR}/twenty.env"
PROMPT_LIB_IMG_ENV_EXPECTED="${TMP_DIR}/prompt-lib-img.env"
IMAGIA_ENV_EXPECTED="${TMP_DIR}/imagia.env"
MIMIFIT_RESOLVER_ENV_EXPECTED="${TMP_DIR}/mimifit-signed-url-resolver.env"
trap 'rm -rf "${TMP_DIR}"' EXIT

sops -d "${SECRETS_FILE}" > "${TMP_DEC}"

SSH_HOST="$(yq -r '.poppy.ssh_host' "${TMP_DEC}")"
EXPECTED_ROOT_FOLDER_ID="$(yq -r '.rclone.gdrive_capsule.root_folder_id' "${TMP_DEC}")"

# Generate expected env files exactly like deploy script
VIKUNJA_JWT_SECRET="$(yq -r '.apps.vikunja.jwt_secret' "${TMP_DEC}")"
VIKUNJA_PUBLIC_URL="$(yq -r '.apps.vikunja.public_url' "${TMP_DEC}")"
# Moodboard -> Inspiration canary: mirror deploy script selectors.
GARAGE_BUCKET="$(yq -r '.apps.inspiration.garage_bucket // .apps.moodboard.garage_bucket' "${TMP_DEC}")"
GARAGE_ACCESS_KEY_ID="$(yq -r '.apps.inspiration.garage_access_key_id // .apps.moodboard.garage_access_key_id' "${TMP_DEC}")"
GARAGE_SECRET_ACCESS_KEY="$(yq -r '.apps.inspiration.garage_secret_access_key // .apps.moodboard.garage_secret_access_key' "${TMP_DEC}")"
GEMINI_API_KEY="$(yq -r '.apps.moodboard.gemini_api_key' "${TMP_DEC}")"
# shellcheck disable=SC1090
source "${MOODBOARD_RELEASE_ENV}"
# shellcheck disable=SC1090
source "${INSPIRATION_RELEASE_ENV}"
# shellcheck disable=SC1090
source "${PROMPT_LIB_IMG_RELEASE_ENV}"
# shellcheck disable=SC1090
source "${IMAGIA_RELEASE_ENV}"
: "${MOODBOARD_IMAGE:?Missing MOODBOARD_IMAGE in ${MOODBOARD_RELEASE_ENV}}"
: "${INSPIRATION_IMAGE:?Missing INSPIRATION_IMAGE in ${INSPIRATION_RELEASE_ENV}}"
: "${PROMPT_LIB_IMG_IMAGE:?Missing PROMPT_LIB_IMG_IMAGE in ${PROMPT_LIB_IMG_RELEASE_ENV}}"
: "${IMAGIA_IMAGE:?Missing IMAGIA_IMAGE in ${IMAGIA_RELEASE_ENV}}"
require_pinned_image_ref "MOODBOARD_IMAGE" "${MOODBOARD_IMAGE}"
require_pinned_image_ref "INSPIRATION_IMAGE" "${INSPIRATION_IMAGE}"
require_pinned_image_ref "PROMPT_LIB_IMG_IMAGE" "${PROMPT_LIB_IMG_IMAGE}"
require_pinned_image_ref "IMAGIA_IMAGE" "${IMAGIA_IMAGE}"
MOODBOARD_IMAGE_DIGEST="$(image_digest "${MOODBOARD_IMAGE}")"
INSPIRATION_IMAGE_DIGEST="$(image_digest "${INSPIRATION_IMAGE}")"
PROMPT_LIB_IMG_IMAGE_DIGEST="$(image_digest "${PROMPT_LIB_IMG_IMAGE}")"
IMAGIA_IMAGE_DIGEST="$(image_digest "${IMAGIA_IMAGE}")"
GARAGE_RPC_SECRET="$(yq -r '.apps.garage.rpc_secret' "${TMP_DEC}")"
GARAGE_ADMIN_TOKEN="$(yq -r '.apps.garage.admin_token' "${TMP_DEC}")"
GARAGE_METRICS_TOKEN="$(yq -r '.apps.garage.metrics_token' "${TMP_DEC}")"
MEMOS_GARAGE_ACCESS_KEY_ID="$(yq -r '.apps.memos.garage_access_key_id' "${TMP_DEC}")"
MEMOS_GARAGE_SECRET_ACCESS_KEY="$(yq -r '.apps.memos.garage_secret_access_key' "${TMP_DEC}")"
PROMPT_LIB_IMG_GARAGE_ACCESS_KEY_ID="$(yq -r '.apps.prompt_lib_img.garage_access_key_id // .apps.memos.garage_access_key_id' "${TMP_DEC}")"
PROMPT_LIB_IMG_GARAGE_SECRET_ACCESS_KEY="$(yq -r '.apps.prompt_lib_img.garage_secret_access_key // .apps.memos.garage_secret_access_key' "${TMP_DEC}")"
IMAGIA_GARAGE_ACCESS_KEY_ID="$(yq -r '.apps.imagia.garage_access_key_id' "${TMP_DEC}")"
IMAGIA_GARAGE_SECRET_ACCESS_KEY="$(yq -r '.apps.imagia.garage_secret_access_key' "${TMP_DEC}")"
MIMIFIT_GARAGE_ACCESS_KEY_ID="$(yq -r '.apps.mimifit.garage_access_key_id // .apps.memos.garage_access_key_id' "${TMP_DEC}")"
MIMIFIT_GARAGE_SECRET_ACCESS_KEY="$(yq -r '.apps.mimifit.garage_secret_access_key // .apps.memos.garage_secret_access_key' "${TMP_DEC}")"
MIMIFIT_RESOLVER_BEARER_TOKEN="$(yq -r '.apps.mimifit.resolver_bearer_token // .apps.garage.admin_token' "${TMP_DEC}")"

# Twenty secrets
TWENTY_PG_PASSWORD="$(yq -r '.apps.twenty.pg_database_password' "${TMP_DEC}")"
TWENTY_APP_SECRET="$(yq -r '.apps.twenty.app_secret' "${TMP_DEC}")"
TWENTY_GOOGLE_CLIENT_ID="$(yq -r '.apps.twenty.google_client_id' "${TMP_DEC}")"
TWENTY_GOOGLE_CLIENT_SECRET="$(yq -r '.apps.twenty.google_client_secret' "${TMP_DEC}")"
TWENTY_SERVER_URL="$(yq -r '.apps.twenty.server_url' "${TMP_DEC}")"
TWENTY_STORAGE_ACCESS_KEY_ID="$(yq -r '.apps.twenty.storage_access_key_id' "${TMP_DEC}")"
TWENTY_STORAGE_SECRET_ACCESS_KEY="$(yq -r '.apps.twenty.storage_secret_access_key' "${TMP_DEC}")"

python3 - "${VIKUNJA_ENV_TPL}" "${VIKUNJA_JWT_SECRET}" "${VIKUNJA_PUBLIC_URL}" > "${VIKUNJA_ENV_EXPECTED}" <<'PY'
import sys
template = open(sys.argv[1]).read()
print(template.replace("{{VIKUNJA_JWT_SECRET}}", sys.argv[2]).replace("{{VIKUNJA_PUBLIC_URL}}", sys.argv[3]))
PY

python3 - "${MOODBOARD_ENV_TPL}" "${GARAGE_BUCKET}" "${GARAGE_ACCESS_KEY_ID}" "${GARAGE_SECRET_ACCESS_KEY}" "${GEMINI_API_KEY}" "${MOODBOARD_IMAGE}" > "${MOODBOARD_ENV_EXPECTED}" <<'PY'
import sys
template = open(sys.argv[1]).read()
bucket, key_id, secret_key, gemini, image_ref = sys.argv[2:]
result = template.replace("{{GARAGE_BUCKET}}", bucket)
result = result.replace("{{GARAGE_ACCESS_KEY_ID}}", key_id)
result = result.replace("{{GARAGE_SECRET_ACCESS_KEY}}", secret_key)
result = result.replace("{{GEMINI_API_KEY}}", gemini)
result = result.replace("{{MOODBOARD_IMAGE}}", image_ref)
print(result)
PY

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

python3 - "${PROMPT_LIB_IMG_ENV_TPL}" "${PROMPT_LIB_IMG_GARAGE_ACCESS_KEY_ID}" "${PROMPT_LIB_IMG_GARAGE_SECRET_ACCESS_KEY}" "${PROMPT_LIB_IMG_IMAGE}" > "${PROMPT_LIB_IMG_ENV_EXPECTED}" <<'PYPLI'
import sys
template = open(sys.argv[1]).read()
print(template
    .replace("{{PROMPT_LIB_IMG_GARAGE_ACCESS_KEY_ID}}", sys.argv[2])
    .replace("{{PROMPT_LIB_IMG_GARAGE_SECRET_ACCESS_KEY}}", sys.argv[3])
    .replace("{{PROMPT_LIB_IMG_IMAGE}}", sys.argv[4]))
PYPLI

python3 - "${IMAGIA_ENV_TPL}" "${IMAGIA_GARAGE_ACCESS_KEY_ID}" "${IMAGIA_GARAGE_SECRET_ACCESS_KEY}" "${IMAGIA_IMAGE}" > "${IMAGIA_ENV_EXPECTED}" <<'PYIMAGIACHECK'
import sys
template = open(sys.argv[1]).read()
print(template
    .replace("{{IMAGIA_GARAGE_ACCESS_KEY_ID}}", sys.argv[2])
    .replace("{{IMAGIA_GARAGE_SECRET_ACCESS_KEY}}", sys.argv[3])
    .replace("{{IMAGIA_IMAGE}}", sys.argv[4]))
PYIMAGIACHECK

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

echo "[INFO] Remote checks on ${SSH_HOST}"
ssh "${SSH_HOST}" "proxmox-backup-manager datastore list >/dev/null && echo '[OK] datastore list'"
ssh "${SSH_HOST}" "crontab -l | grep '/root/sync-capsule.sh' >/dev/null && echo '[OK] cron line present'"
ssh "${SSH_HOST}" "systemctl is-enabled memos.service >/dev/null && echo '[OK] memos.service enabled'"
ssh "${SSH_HOST}" "systemctl is-enabled vikunja.service >/dev/null && echo '[OK] vikunja.service enabled'"
ssh "${SSH_HOST}" "if systemctl is-enabled moodboard.service >/dev/null 2>&1; then echo '[ERROR] moodboard.service still enabled after cleanup'; exit 1; else echo '[OK] moodboard.service disabled (legacy retired)'; fi"
ssh "${SSH_HOST}" "systemctl is-enabled inspiration.service >/dev/null && echo '[OK] inspiration.service enabled'"
ssh "${SSH_HOST}" "podman ps --format '{{.Names}}' | grep -q '^vikunja$' && echo '[OK] vikunja podman running' || echo '[WARN] vikunja not in podman'"
ssh "${SSH_HOST}" "podman ps --format '{{.Names}}' | grep -q '^memos$' && echo '[OK] memos podman running' || echo '[WARN] memos not in podman'"
ssh "${SSH_HOST}" "if podman ps --format '{{.Names}}' | grep -q '^moodboard-app$'; then echo '[ERROR] moodboard podman still running after cleanup'; exit 1; else echo '[OK] moodboard podman stopped (legacy retired)'; fi"
ssh "${SSH_HOST}" "podman ps --format '{{.Names}}' | grep -q '^inspiration-app$' && echo '[OK] inspiration podman running' || echo '[WARN] inspiration not in podman'"
ssh "${SSH_HOST}" "podman inspect inspiration-app --format '{{.ImageName}} {{.Image}}' 2>/dev/null | grep -q 'sha256:${INSPIRATION_IMAGE_DIGEST}' && echo '[OK] inspiration running image digest matches release.conf'"
ssh "${SSH_HOST}" "curl -fsS http://127.0.0.1:3007/ >/dev/null && echo '[OK] inspiration local HTTP 3007'"
ssh "${SSH_HOST}" "curl -fsS http://127.0.0.1:9100/metrics >/dev/null && echo '[OK] node exporter endpoint local'"
ssh "${SSH_HOST}" "if systemctl is-enabled memos-backup.timer >/dev/null 2>&1; then echo '[WARN] memos-backup.timer still enabled (legacy)'; else echo '[OK] memos-backup.timer disabled (legacy)'; fi"
ssh "${SSH_HOST}" "if systemctl is-enabled memos-s3-backup.timer >/dev/null 2>&1; then echo '[WARN] memos-s3-backup.timer still enabled (legacy)'; else echo '[OK] memos-s3-backup.timer disabled (legacy)'; fi"
ssh "${SSH_HOST}" "systemctl is-enabled garage.service >/dev/null && echo '[OK] garage.service enabled'"
ssh "${SSH_HOST}" "podman ps --format '{{.Names}}' | grep -q '^garage$' && echo '[OK] garage podman running' || echo '[WARN] garage not in podman'"
ssh "${SSH_HOST}" "systemctl is-enabled twenty.service >/dev/null && echo '[OK] twenty.service enabled'"
ssh "${SSH_HOST}" "podman ps --format '{{.Names}}' | grep -q '^twenty-server$' && echo '[OK] twenty podman running' || echo '[WARN] twenty not in podman'"
ssh "${SSH_HOST}" "if systemctl is-enabled twenty-backup.timer >/dev/null 2>&1; then echo '[WARN] twenty-backup.timer still enabled (legacy)'; else echo '[OK] twenty-backup.timer disabled (legacy)'; fi"
ssh "${SSH_HOST}" "systemctl is-enabled mimifit-signed-url-resolver.service >/dev/null && echo '[OK] mimifit-signed-url-resolver.service enabled'"
ssh "${SSH_HOST}" "systemctl is-active mimifit-signed-url-resolver.service >/dev/null && echo '[OK] mimifit-signed-url-resolver.service active'"
ssh "${SSH_HOST}" "podman ps --format '{{.Names}}' | grep -q '^mimifit-signed-url-resolver$' && echo '[OK] mimifit resolver podman running' || { echo '[ERROR] mimifit resolver not in podman'; exit 1; }"
ssh "${SSH_HOST}" "curl -fsS http://127.0.0.1:8787/health >/dev/null && echo '[OK] mimifit resolver health local'"
ssh "${SSH_HOST}" "grep -q '^S3_BUCKET=mimifit-media$' /root/apps/mimifit-signed-url-resolver/.env && echo '[OK] mimifit resolver bucket mimifit-media'"
ssh "${SSH_HOST}" "podman exec garage /garage bucket list 2>/dev/null | grep -q 'mimifit-media' && echo '[OK] mimifit-media bucket exists'"
ssh "${SSH_HOST}" "systemctl is-enabled prompt-lib-img.service >/dev/null && echo '[OK] prompt-lib-img.service enabled'"
ssh "${SSH_HOST}" "podman ps --format '{{.Names}}' | grep -q '^prompt-lib-img$' && echo '[OK] prompt-lib-img podman running' || echo '[WARN] prompt-lib-img not in podman'"
ssh "${SSH_HOST}" "podman inspect prompt-lib-img --format '{{.ImageName}} {{.Image}}' 2>/dev/null | grep -q 'sha256:${PROMPT_LIB_IMG_IMAGE_DIGEST}' && echo '[OK] prompt-lib-img running image digest matches release.conf'"
ssh "${SSH_HOST}" "systemctl is-enabled imagia.service >/dev/null && echo '[OK] imagia.service enabled'"
ssh "${SSH_HOST}" "podman ps --format '{{.Names}}' | grep -q '^imagia$' && echo '[OK] imagia podman running' || { echo '[ERROR] imagia not in podman'; exit 1; }"
ssh "${SSH_HOST}" "podman inspect imagia --format '{{.ImageName}} {{.Image}}' 2>/dev/null | grep -q 'sha256:${IMAGIA_IMAGE_DIGEST}' && echo '[OK] imagia running image digest matches release.conf'"
ssh "${SSH_HOST}" "systemctl is-enabled inspiration-restic-backup.timer >/dev/null && echo '[OK] inspiration-restic-backup.timer enabled'"
ssh "${SSH_HOST}" "systemctl is-active inspiration-restic-backup.timer >/dev/null && echo '[OK] inspiration-restic-backup.timer active'"
ssh "${SSH_HOST}" "if systemctl is-enabled moodboard-restic-backup.timer >/dev/null 2>&1; then echo '[ERROR] moodboard-restic-backup.timer still enabled after cleanup'; exit 1; else echo '[OK] moodboard-restic-backup.timer disabled (legacy retired)'; fi"
ssh "${SSH_HOST}" "if systemctl is-active moodboard-restic-backup.timer >/dev/null 2>&1; then echo '[ERROR] moodboard-restic-backup.timer still active after cleanup'; exit 1; else echo '[OK] moodboard-restic-backup.timer inactive (legacy retired)'; fi"
ssh "${SSH_HOST}" "systemctl is-enabled prompt-lib-img-restic-backup.timer >/dev/null && echo '[OK] prompt-lib-img-restic-backup.timer enabled'"
ssh "${SSH_HOST}" "systemctl is-active prompt-lib-img-restic-backup.timer >/dev/null && echo '[OK] prompt-lib-img-restic-backup.timer active'"
ssh "${SSH_HOST}" "systemctl is-enabled imagia-restic-backup.timer >/dev/null && echo '[OK] imagia-restic-backup.timer enabled'"
ssh "${SSH_HOST}" "systemctl is-active imagia-restic-backup.timer >/dev/null && echo '[OK] imagia-restic-backup.timer active'"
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
ssh "${SSH_HOST}" "EXPECTED_ROOT_FOLDER_ID='${EXPECTED_ROOT_FOLDER_ID}' bash -s" < "${VERIFY_SCRIPT}"

echo "[INFO] Drift check (SoT vs remote files)"
DRIFT=0

DRIFT_MAP=(
  "${REPO_ROOT}/hosts/poppy/apps/memos/compose.yml|/root/apps/memos/compose.yml"
  "${REPO_ROOT}/hosts/poppy/apps/vikunja/compose.yml|/root/apps/vikunja/compose.yml"
  "${REPO_ROOT}/hosts/poppy/apps/moodboard/compose.yml|/root/apps/moodboard/compose.yml"
  "${REPO_ROOT}/hosts/poppy/apps/inspiration/compose.yml|/root/apps/inspiration/compose.yml"
  "${VIKUNJA_ENV_EXPECTED}|/root/apps/vikunja/.env"
  "${MOODBOARD_ENV_EXPECTED}|/root/apps/moodboard/.env"
  "${MOODBOARD_ENV_EXPECTED}|/root/apps/moodboard/.env.prod"
  "${INSPIRATION_ENV_EXPECTED}|/root/apps/inspiration/.env"
  "${INSPIRATION_ENV_EXPECTED}|/root/apps/inspiration/.env.prod"
  "${REPO_ROOT}/hosts/poppy/apps/garage/compose.yml|/root/apps/garage/compose.yml"
  "${GARAGE_CONFIG_EXPECTED}|/root/apps/garage/garage-prod.toml"
  "${REPO_ROOT}/hosts/poppy/systemd/memos.service|/etc/systemd/system/memos.service"
  "${REPO_ROOT}/hosts/poppy/systemd/vikunja.service|/etc/systemd/system/vikunja.service"
  "${REPO_ROOT}/hosts/poppy/systemd/moodboard.service|/etc/systemd/system/moodboard.service"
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
  "${REPO_ROOT}/hosts/poppy/apps/prompt-lib-img/compose.yml|/root/apps/prompt-lib-img/compose.yml"
  "${PROMPT_LIB_IMG_ENV_EXPECTED}|/root/apps/prompt-lib-img/.env"
  "${REPO_ROOT}/hosts/poppy/systemd/prompt-lib-img.service|/etc/systemd/system/prompt-lib-img.service"
  "${REPO_ROOT}/hosts/poppy/scripts/restic/restic-restore.sh|/root/apps/restic/restic-restore.sh"
  "${REPO_ROOT}/hosts/poppy/scripts/restic/restic-restore-stack.sh|/root/apps/restic/restic-restore-stack.sh"
  "${REPO_ROOT}/hosts/poppy/scripts/restic/restic-smoke-restore-all.sh|/root/apps/restic/restic-smoke-restore-all.sh"
  "${REPO_ROOT}/hosts/poppy/scripts/restic/prompt-lib-img-restic-backup.sh|/root/apps/restic/prompt-lib-img-restic-backup.sh"
  "${REPO_ROOT}/hosts/poppy/scripts/restic/imagia-restic-backup.sh|/root/apps/restic/imagia-restic-backup.sh"
  "${REPO_ROOT}/hosts/poppy/scripts/restic/inspiration-restic-backup.sh|/root/apps/restic/inspiration-restic-backup.sh"
  "${REPO_ROOT}/hosts/poppy/systemd/imagia-restic-backup.service|/etc/systemd/system/imagia-restic-backup.service"
  "${REPO_ROOT}/hosts/poppy/systemd/imagia-restic-backup.timer|/etc/systemd/system/imagia-restic-backup.timer"
  "${REPO_ROOT}/hosts/poppy/systemd/inspiration-restic-backup.service|/etc/systemd/system/inspiration-restic-backup.service"
  "${REPO_ROOT}/hosts/poppy/systemd/inspiration-restic-backup.timer|/etc/systemd/system/inspiration-restic-backup.timer"
  "${REPO_ROOT}/hosts/poppy/systemd/prompt-lib-img-restic-backup.service|/etc/systemd/system/prompt-lib-img-restic-backup.service"
  "${REPO_ROOT}/hosts/poppy/systemd/prompt-lib-img-restic-backup.timer|/etc/systemd/system/prompt-lib-img-restic-backup.timer"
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