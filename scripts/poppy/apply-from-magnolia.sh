#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-apply}"
if [[ "${MODE}" != "apply" && "${MODE}" != "dry-run" ]]; then
  echo "Usage: $0 [apply|dry-run]" >&2
  exit 1
fi

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SECRETS_FILE="${REPO_ROOT}/secrets/poppy.yaml"
REMOTE_APPLY="${REPO_ROOT}/hosts/poppy/bootstrap/apply-remote.sh"

# ── App sources ─────────────────────────────────────────────
MEMOS_COMPOSE="${REPO_ROOT}/hosts/poppy/apps/memos/compose.yml"
VIKUNJA_COMPOSE="${REPO_ROOT}/hosts/poppy/apps/vikunja/compose.yml"
VIKUNJA_ENV_TPL="${REPO_ROOT}/hosts/poppy/apps/vikunja/.env.template"
MOODBOARD_COMPOSE="${REPO_ROOT}/hosts/poppy/apps/moodboard/compose.yml"
MOODBOARD_ENV_TPL="${REPO_ROOT}/hosts/poppy/apps/moodboard/.env.template"
MOODBOARD_RELEASE_ENV="${REPO_ROOT}/hosts/poppy/apps/moodboard/release.conf"
INSPIRATION_APP_DIR="${REPO_ROOT}/hosts/poppy/apps/inspiration"
INSPIRATION_COMPOSE="${INSPIRATION_APP_DIR}/compose.yml"
INSPIRATION_ENV_TPL="${INSPIRATION_APP_DIR}/.env.template"
INSPIRATION_RELEASE_ENV="${INSPIRATION_APP_DIR}/release.conf"
GARAGE_COMPOSE="${REPO_ROOT}/hosts/poppy/apps/garage/compose.yml"
GARAGE_CONFIG_TPL="${REPO_ROOT}/hosts/poppy/apps/garage/garage-prod.toml.template"
MIMIFIT_RESOLVER_COMPOSE="${REPO_ROOT}/hosts/poppy/apps/mimifit-signed-url-resolver/compose.yml"
MIMIFIT_RESOLVER_CONTAINERFILE="${REPO_ROOT}/hosts/poppy/apps/mimifit-signed-url-resolver/Containerfile"
MIMIFIT_RESOLVER_PACKAGE_JSON="${REPO_ROOT}/hosts/poppy/apps/mimifit-signed-url-resolver/package.json"
MIMIFIT_RESOLVER_SRC="${REPO_ROOT}/hosts/poppy/apps/mimifit-signed-url-resolver/src/index.ts"
MIMIFIT_RESOLVER_ENV_TPL="${REPO_ROOT}/hosts/poppy/apps/mimifit-signed-url-resolver/.env.template"
PROMPT_LIB_IMG_APP_DIR="${REPO_ROOT}/hosts/poppy/apps/prompt-lib-img"
PROMPT_LIB_IMG_COMPOSE="${PROMPT_LIB_IMG_APP_DIR}/compose.yml"
PROMPT_LIB_IMG_ENV_TPL="${PROMPT_LIB_IMG_APP_DIR}/.env.template"
PROMPT_LIB_IMG_RELEASE_ENV="${PROMPT_LIB_IMG_APP_DIR}/release.conf"
IMAGIA_APP_DIR="${REPO_ROOT}/hosts/poppy/apps/imagia"
IMAGIA_COMPOSE="${IMAGIA_APP_DIR}/compose.yml"
IMAGIA_ENV_TPL="${IMAGIA_APP_DIR}/.env.template"
IMAGIA_RELEASE_ENV="${IMAGIA_APP_DIR}/release.conf"

# ── Script backups ─────────────────────────────────────────
MEMOS_BACKUP="${REPO_ROOT}/hosts/poppy/scripts/memos-backup.sh"
MEMOS_UPLOAD="${REPO_ROOT}/hosts/poppy/scripts/memos-upload-backups.sh"
VIKUNJA_BACKUP="${REPO_ROOT}/hosts/poppy/scripts/vikunja-backup.sh"
VIKUNJA_UPLOAD="${REPO_ROOT}/hosts/poppy/scripts/vikunja-upload-backups.sh"
MOODBOARD_BACKUP="${REPO_ROOT}/hosts/poppy/scripts/moodboard-backup.sh"

# ── Systemd backup ─────────────────────────────────────────
MEMOS_BACKUP_SVC="${REPO_ROOT}/hosts/poppy/systemd/memos-backup.service"
MEMOS_BACKUP_TMR="${REPO_ROOT}/hosts/poppy/systemd/memos-backup.timer"
MEMOS_S3_BACKUP_SVC="${REPO_ROOT}/hosts/poppy/systemd/memos-s3-backup.service"
MEMOS_S3_BACKUP_TMR="${REPO_ROOT}/hosts/poppy/systemd/memos-s3-backup.timer"

# ── Systemd app units ──────────────────────────────────────
MEMOS_SVC="${REPO_ROOT}/hosts/poppy/systemd/memos.service"
VIKUNJA_SVC="${REPO_ROOT}/hosts/poppy/systemd/vikunja.service"
MOODBOARD_SVC="${REPO_ROOT}/hosts/poppy/systemd/moodboard.service"
INSPIRATION_SVC="${REPO_ROOT}/hosts/poppy/systemd/inspiration.service"
GARAGE_SVC="${REPO_ROOT}/hosts/poppy/systemd/garage.service"
MIMIFIT_RESOLVER_SVC="${REPO_ROOT}/hosts/poppy/systemd/mimifit-signed-url-resolver.service"
PROMPT_LIB_IMG_SVC="${REPO_ROOT}/hosts/poppy/systemd/prompt-lib-img.service"
IMAGIA_SVC="${REPO_ROOT}/hosts/poppy/systemd/imagia.service"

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
RESTIC_VIKUNJA_BACKUP="${REPO_ROOT}/hosts/poppy/scripts/restic/vikunja-restic-backup.sh"
RESTIC_MOODBOARD_BACKUP="${REPO_ROOT}/hosts/poppy/scripts/restic/moodboard-restic-backup.sh"
RESTIC_INSPIRATION_BACKUP="${REPO_ROOT}/hosts/poppy/scripts/restic/inspiration-restic-backup.sh"
RESTIC_TWENTY_BACKUP="${REPO_ROOT}/hosts/poppy/scripts/restic/twenty-restic-backup.sh"
RESTIC_GARAGE_BACKUP="${REPO_ROOT}/hosts/poppy/scripts/restic/garage-restic-backup.sh"
RESTIC_PROMPT_LIB_IMG_BACKUP="${REPO_ROOT}/hosts/poppy/scripts/restic/prompt-lib-img-restic-backup.sh"
RESTIC_IMAGIA_BACKUP="${REPO_ROOT}/hosts/poppy/scripts/restic/imagia-restic-backup.sh"
RESTIC_SMOKE_ALL="${REPO_ROOT}/hosts/poppy/scripts/restic/restic-smoke-restore-all.sh"
RESTIC_SNAPSHOTS_METRICS="${REPO_ROOT}/hosts/poppy/scripts/restic/restic-snapshots-metrics.sh"
RESTIC_SNAPSHOTS_METRICS_SVC="${REPO_ROOT}/hosts/poppy/systemd/restic-snapshots-metrics.service"
RESTIC_SNAPSHOTS_METRICS_TMR="${REPO_ROOT}/hosts/poppy/systemd/restic-snapshots-metrics.timer"
NODE_EXPORTER_DEFAULT="${REPO_ROOT}/hosts/poppy/config/prometheus-node-exporter.default"
MEMOS_RESTIC_BACKUP_SVC="${REPO_ROOT}/hosts/poppy/systemd/memos-restic-backup.service"
MEMOS_RESTIC_BACKUP_TMR="${REPO_ROOT}/hosts/poppy/systemd/memos-restic-backup.timer"
VIKUNJA_RESTIC_BACKUP_SVC="${REPO_ROOT}/hosts/poppy/systemd/vikunja-restic-backup.service"
VIKUNJA_RESTIC_BACKUP_TMR="${REPO_ROOT}/hosts/poppy/systemd/vikunja-restic-backup.timer"
MOODBOARD_RESTIC_BACKUP_SVC="${REPO_ROOT}/hosts/poppy/systemd/moodboard-restic-backup.service"
MOODBOARD_RESTIC_BACKUP_TMR="${REPO_ROOT}/hosts/poppy/systemd/moodboard-restic-backup.timer"
INSPIRATION_RESTIC_BACKUP_SVC="${REPO_ROOT}/hosts/poppy/systemd/inspiration-restic-backup.service"
INSPIRATION_RESTIC_BACKUP_TMR="${REPO_ROOT}/hosts/poppy/systemd/inspiration-restic-backup.timer"
TWENTY_RESTIC_BACKUP_SVC="${REPO_ROOT}/hosts/poppy/systemd/twenty-restic-backup.service"
TWENTY_RESTIC_BACKUP_TMR="${REPO_ROOT}/hosts/poppy/systemd/twenty-restic-backup.timer"
GARAGE_RESTIC_BACKUP_SVC="${REPO_ROOT}/hosts/poppy/systemd/garage-restic-backup.service"
GARAGE_RESTIC_BACKUP_TMR="${REPO_ROOT}/hosts/poppy/systemd/garage-restic-backup.timer"
PROMPT_LIB_IMG_RESTIC_BACKUP_SVC="${REPO_ROOT}/hosts/poppy/systemd/prompt-lib-img-restic-backup.service"
PROMPT_LIB_IMG_RESTIC_BACKUP_TMR="${REPO_ROOT}/hosts/poppy/systemd/prompt-lib-img-restic-backup.timer"
IMAGIA_RESTIC_BACKUP_SVC="${REPO_ROOT}/hosts/poppy/systemd/imagia-restic-backup.service"
IMAGIA_RESTIC_BACKUP_TMR="${REPO_ROOT}/hosts/poppy/systemd/imagia-restic-backup.timer"
JUSTFILE_POPPYP="${REPO_ROOT}/hosts/poppy/justfile"

# ── Garage bootstrap ──────────────────────────────────────
GARAGE_BOOTSTRAP="${REPO_ROOT}/hosts/poppy/scripts/garage-bootstrap.sh"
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
  "${MEMOS_COMPOSE}" "${VIKUNJA_COMPOSE}" "${VIKUNJA_ENV_TPL}" \
  "${MOODBOARD_COMPOSE}" "${MOODBOARD_ENV_TPL}" "${MOODBOARD_RELEASE_ENV}" \
  "${INSPIRATION_COMPOSE}" "${INSPIRATION_ENV_TPL}" "${INSPIRATION_RELEASE_ENV}" \
  "${GARAGE_COMPOSE}" "${GARAGE_CONFIG_TPL}" \
  "${MIMIFIT_RESOLVER_COMPOSE}" "${MIMIFIT_RESOLVER_CONTAINERFILE}" "${MIMIFIT_RESOLVER_PACKAGE_JSON}" "${MIMIFIT_RESOLVER_SRC}" "${MIMIFIT_RESOLVER_ENV_TPL}" \
  "${PROMPT_LIB_IMG_COMPOSE}" "${PROMPT_LIB_IMG_ENV_TPL}" "${PROMPT_LIB_IMG_RELEASE_ENV}" "${IMAGIA_COMPOSE}" "${IMAGIA_ENV_TPL}" "${IMAGIA_RELEASE_ENV}" \
  "${MEMOS_BACKUP}" "${MEMOS_UPLOAD}" "${MEMOS_S3_BACKUP}" "${MEMOS_STORAGE_INIT}" "${MEMOS_STORAGE_MIGRATE}" \
  "${VIKUNJA_BACKUP}" "${VIKUNJA_UPLOAD}" "${MOODBOARD_BACKUP}" \
  "${MEMOS_BACKUP_SVC}" "${MEMOS_BACKUP_TMR}" \
  "${MEMOS_S3_BACKUP_SVC}" "${MEMOS_S3_BACKUP_TMR}" \
  "${MEMOS_SVC}" "${VIKUNJA_SVC}" "${MOODBOARD_SVC}" "${INSPIRATION_SVC}" "${GARAGE_SVC}" "${MIMIFIT_RESOLVER_SVC}" "${PROMPT_LIB_IMG_SVC}" "${IMAGIA_SVC}" "${GARAGE_BOOTSTRAP}" \
  "${TWENTY_COMPOSE}" "${TWENTY_ENV_TPL}" "${TWENTY_SVC}" \
  "${TWENTY_BACKUP}" "${TWENTY_BACKUP_SVC}" "${TWENTY_BACKUP_TMR}" \
  "${RESTIC_ENV_TPL}" "${RESTIC_INIT}" \
  "${RESTIC_PRUNE}" "${RESTIC_PRUNE_SVC}" "${RESTIC_PRUNE_TMR}" \
  "${RESTIC_RESTORE}" "${RESTIC_RESTORE_STACK}" "${RESTIC_MEMOS_BACKUP}" "${RESTIC_VIKUNJA_BACKUP}" "${RESTIC_MOODBOARD_BACKUP}" "${RESTIC_INSPIRATION_BACKUP}" "${RESTIC_TWENTY_BACKUP}" "${RESTIC_GARAGE_BACKUP}" "${RESTIC_PROMPT_LIB_IMG_BACKUP}" "${RESTIC_IMAGIA_BACKUP}" "${RESTIC_SMOKE_ALL}" "${RESTIC_SNAPSHOTS_METRICS}" "${RESTIC_SNAPSHOTS_METRICS_SVC}" "${RESTIC_SNAPSHOTS_METRICS_TMR}" "${NODE_EXPORTER_DEFAULT}" \
  "${MEMOS_RESTIC_BACKUP_SVC}" "${MEMOS_RESTIC_BACKUP_TMR}" "${VIKUNJA_RESTIC_BACKUP_SVC}" "${VIKUNJA_RESTIC_BACKUP_TMR}" \
  "${MOODBOARD_RESTIC_BACKUP_SVC}" "${MOODBOARD_RESTIC_BACKUP_TMR}" "${INSPIRATION_RESTIC_BACKUP_SVC}" "${INSPIRATION_RESTIC_BACKUP_TMR}" "${TWENTY_RESTIC_BACKUP_SVC}" "${TWENTY_RESTIC_BACKUP_TMR}" "${GARAGE_RESTIC_BACKUP_SVC}" "${GARAGE_RESTIC_BACKUP_TMR}" "${PROMPT_LIB_IMG_RESTIC_BACKUP_SVC}" "${PROMPT_LIB_IMG_RESTIC_BACKUP_TMR}" "${IMAGIA_RESTIC_BACKUP_SVC}" "${IMAGIA_RESTIC_BACKUP_TMR}" "${JUSTFILE_POPPYP}" \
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
VIKUNJA_ENV="${TMP_DIR}/vikunja.env"
MOODBOARD_ENV="${TMP_DIR}/moodboard.env"
INSPIRATION_ENV="${TMP_DIR}/inspiration.env"
GARAGE_CONFIG="${TMP_DIR}/garage-prod.toml"
MIMIFIT_RESOLVER_ENV="${TMP_DIR}/mimifit-signed-url-resolver.env"
PROMPT_LIB_IMG_ENV="${TMP_DIR}/prompt-lib-img.env"
IMAGIA_ENV="${TMP_DIR}/imagia.env"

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
VIKUNJA_JWT_SECRET="$(yq -r '.apps.vikunja.jwt_secret' "${DECRYPTED}")"
VIKUNJA_PUBLIC_URL="$(yq -r '.apps.vikunja.public_url' "${DECRYPTED}")"
# Moodboard -> Inspiration canary: keep the runtime/service name unchanged, but point S3 to the
# copied Inspiration bucket. Rollback is reverting these selectors to apps.moodboard.* and re-applying.
GARAGE_BUCKET="$(yq -r '.apps.inspiration.garage_bucket // .apps.moodboard.garage_bucket' "${DECRYPTED}")"
GARAGE_ACCESS_KEY_ID="$(yq -r '.apps.inspiration.garage_access_key_id // .apps.moodboard.garage_access_key_id' "${DECRYPTED}")"
GARAGE_SECRET_ACCESS_KEY="$(yq -r '.apps.inspiration.garage_secret_access_key // .apps.moodboard.garage_secret_access_key' "${DECRYPTED}")"
GEMINI_API_KEY="$(yq -r '.apps.moodboard.gemini_api_key' "${DECRYPTED}")"
GARAGE_RPC_SECRET="$(yq -r '.apps.garage.rpc_secret' "${DECRYPTED}")"
GARAGE_ADMIN_TOKEN="$(yq -r '.apps.garage.admin_token' "${DECRYPTED}")"
GARAGE_METRICS_TOKEN="$(yq -r '.apps.garage.metrics_token' "${DECRYPTED}")"
MEMOS_GARAGE_ACCESS_KEY_ID="$(yq -r '.apps.memos.garage_access_key_id' "${DECRYPTED}")"
MEMOS_GARAGE_SECRET_ACCESS_KEY="$(yq -r '.apps.memos.garage_secret_access_key' "${DECRYPTED}")"
MIMIFIT_GARAGE_ACCESS_KEY_ID="$(yq -r '.apps.mimifit.garage_access_key_id // .apps.memos.garage_access_key_id' "${DECRYPTED}")"
MIMIFIT_GARAGE_SECRET_ACCESS_KEY="$(yq -r '.apps.mimifit.garage_secret_access_key // .apps.memos.garage_secret_access_key' "${DECRYPTED}")"
MIMIFIT_RESOLVER_BEARER_TOKEN="$(yq -r '.apps.mimifit.resolver_bearer_token // .apps.garage.admin_token' "${DECRYPTED}")"
PROMPT_LIB_IMG_GARAGE_ACCESS_KEY_ID="$(yq -r '.apps.prompt_lib_img.garage_access_key_id // .apps.memos.garage_access_key_id' "${DECRYPTED}")"
PROMPT_LIB_IMG_GARAGE_SECRET_ACCESS_KEY="$(yq -r '.apps.prompt_lib_img.garage_secret_access_key // .apps.memos.garage_secret_access_key' "${DECRYPTED}")"
IMAGIA_GARAGE_ACCESS_KEY_ID="$(yq -r '.apps.imagia.garage_access_key_id' "${DECRYPTED}")"
IMAGIA_GARAGE_SECRET_ACCESS_KEY="$(yq -r '.apps.imagia.garage_secret_access_key' "${DECRYPTED}")"

# Twenty secrets
TWENTY_PG_PASSWORD="$(yq -r '.apps.twenty.pg_database_password' "${DECRYPTED}")"
TWENTY_APP_SECRET="$(yq -r '.apps.twenty.app_secret' "${DECRYPTED}")"
TWENTY_GOOGLE_CLIENT_ID="$(yq -r '.apps.twenty.google_client_id' "${DECRYPTED}")"
TWENTY_GOOGLE_CLIENT_SECRET="$(yq -r '.apps.twenty.google_client_secret' "${DECRYPTED}")"
TWENTY_SERVER_URL="$(yq -r '.apps.twenty.server_url' "${DECRYPTED}")"
TWENTY_STORAGE_ACCESS_KEY_ID="$(yq -r '.apps.twenty.storage_access_key_id' "${DECRYPTED}")"
TWENTY_STORAGE_SECRET_ACCESS_KEY="$(yq -r '.apps.twenty.storage_secret_access_key' "${DECRYPTED}")"

RESTIC_PASSWORD="$(yq -r '.apps.restic.password' "${DECRYPTED}")"

# Non-secret immutable release refs (tag + digest)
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

for v in SSH_HOST CLIENT_ID CLIENT_SECRET GDRIVE_TOKEN CAPSULE_TOKEN ROOT_FOLDER_ID DEST_SUBPATH SCHEDULE_CRON MEMOS_GARAGE_ACCESS_KEY_ID MEMOS_GARAGE_SECRET_ACCESS_KEY MIMIFIT_GARAGE_ACCESS_KEY_ID MIMIFIT_GARAGE_SECRET_ACCESS_KEY MIMIFIT_RESOLVER_BEARER_TOKEN PROMPT_LIB_IMG_GARAGE_ACCESS_KEY_ID PROMPT_LIB_IMG_GARAGE_SECRET_ACCESS_KEY IMAGIA_GARAGE_ACCESS_KEY_ID IMAGIA_GARAGE_SECRET_ACCESS_KEY TWENTY_PG_PASSWORD TWENTY_APP_SECRET TWENTY_GOOGLE_CLIENT_ID TWENTY_GOOGLE_CLIENT_SECRET TWENTY_STORAGE_ACCESS_KEY_ID TWENTY_STORAGE_SECRET_ACCESS_KEY RESTIC_PASSWORD; do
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
echo "[\$(date)] Demarrage de la synchro vers Google Drive (folderID -> ${DEST_SUBPATH}/)..."
rclone sync /backup-disk "gdrive_capsule:${DEST_SUBPATH}" \\
  --transfers=4 --fast-list --progress --log-level INFO \\
  --log-file /var/log/rclone-sync.log
echo "[\$(date)] Synchro terminee."
EOF
chmod 700 "${SYNC_SCRIPT}"

printf "%s /root/sync-capsule.sh > /var/log/rclone-sync.log 2>&1\n" "${SCHEDULE_CRON}" > "${CRON_LINE_FILE}"

# ── Génère .env depuis templates ──────────────────────────
python3 - "${VIKUNJA_ENV_TPL}" "${VIKUNJA_JWT_SECRET}" "${VIKUNJA_PUBLIC_URL}" > "${VIKUNJA_ENV}" <<'PY2'
import sys
template = open(sys.argv[1]).read()
jwt = sys.argv[2]
url = sys.argv[3]
result = template.replace("{{VIKUNJA_JWT_SECRET}}", jwt)
result = result.replace("{{VIKUNJA_PUBLIC_URL}}", url)
print(result)
PY2

python3 - "${MOODBOARD_ENV_TPL}" "${GARAGE_BUCKET}" "${GARAGE_ACCESS_KEY_ID}" "${GARAGE_SECRET_ACCESS_KEY}" "${GEMINI_API_KEY}" "${MOODBOARD_IMAGE}" > "${MOODBOARD_ENV}" <<'PY3'
import sys
template = open(sys.argv[1]).read()
bucket, key_id, secret_key, gemini, image_ref = sys.argv[2:]
result = template.replace("{{GARAGE_BUCKET}}", bucket)
result = result.replace("{{GARAGE_ACCESS_KEY_ID}}", key_id)
result = result.replace("{{GARAGE_SECRET_ACCESS_KEY}}", secret_key)
result = result.replace("{{GEMINI_API_KEY}}", gemini)
result = result.replace("{{MOODBOARD_IMAGE}}", image_ref)
print(result)
PY3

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

python3 - "${PROMPT_LIB_IMG_ENV_TPL}" "${PROMPT_LIB_IMG_GARAGE_ACCESS_KEY_ID}" "${PROMPT_LIB_IMG_GARAGE_SECRET_ACCESS_KEY}" "${PROMPT_LIB_IMG_IMAGE}" > "${PROMPT_LIB_IMG_ENV}" <<'PYPROMPT'
import sys
template = open(sys.argv[1]).read()
print(template
    .replace("{{PROMPT_LIB_IMG_GARAGE_ACCESS_KEY_ID}}", sys.argv[2])
    .replace("{{PROMPT_LIB_IMG_GARAGE_SECRET_ACCESS_KEY}}", sys.argv[3])
    .replace("{{PROMPT_LIB_IMG_IMAGE}}", sys.argv[4]))
PYPROMPT

python3 - "${IMAGIA_ENV_TPL}" "${IMAGIA_GARAGE_ACCESS_KEY_ID}" "${IMAGIA_GARAGE_SECRET_ACCESS_KEY}" "${IMAGIA_IMAGE}" > "${IMAGIA_ENV}" <<'PYIMAGIA'
import sys
template = open(sys.argv[1]).read()
print(template
    .replace("{{IMAGIA_GARAGE_ACCESS_KEY_ID}}", sys.argv[2])
    .replace("{{IMAGIA_GARAGE_SECRET_ACCESS_KEY}}", sys.argv[3])
    .replace("{{IMAGIA_IMAGE}}", sys.argv[4]))
PYIMAGIA

REMOTE_STAGE="/var/lib/poppy-deploy"
ssh "${SSH_HOST}" "mkdir -p '${REMOTE_STAGE}' && chmod 700 '${REMOTE_STAGE}'"

echo "[INFO] Copying files to ${SSH_HOST}:${REMOTE_STAGE}/"
scp -q "${RCLONE_CONF}" "${SSH_HOST}:${REMOTE_STAGE}/rclone.conf"
scp -q "${SYNC_SCRIPT}" "${SSH_HOST}:${REMOTE_STAGE}/sync-capsule.sh"
scp -q "${CRON_LINE_FILE}" "${SSH_HOST}:${REMOTE_STAGE}/cron-line.txt"
scp -q "${REMOTE_APPLY}" "${SSH_HOST}:${REMOTE_STAGE}/apply-remote.sh"

# Backup scripts
scp -q "${MEMOS_BACKUP}" "${SSH_HOST}:${REMOTE_STAGE}/memos-backup.sh"
scp -q "${MEMOS_UPLOAD}" "${SSH_HOST}:${REMOTE_STAGE}/memos-upload-backups.sh"
scp -q "${MEMOS_S3_BACKUP}" "${SSH_HOST}:${REMOTE_STAGE}/memos-backup-s3.sh"
scp -q "${MEMOS_STORAGE_INIT}" "${SSH_HOST}:${REMOTE_STAGE}/memos-storage-init.sh"
scp -q "${MEMOS_STORAGE_MIGRATE}" "${SSH_HOST}:${REMOTE_STAGE}/memos-storage-migrate.sh"
scp -q "${VIKUNJA_BACKUP}" "${SSH_HOST}:${REMOTE_STAGE}/vikunja-backup.sh"
scp -q "${VIKUNJA_UPLOAD}" "${SSH_HOST}:${REMOTE_STAGE}/vikunja-upload-backups.sh"
scp -q "${MOODBOARD_BACKUP}" "${SSH_HOST}:${REMOTE_STAGE}/moodboard-backup.sh"

# Systemd backup units
scp -q "${MEMOS_BACKUP_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/memos-backup.service"
scp -q "${MEMOS_BACKUP_TMR}" "${SSH_HOST}:${REMOTE_STAGE}/memos-backup.timer"
scp -q "${MEMOS_S3_BACKUP_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/memos-s3-backup.service"
scp -q "${MEMOS_S3_BACKUP_TMR}" "${SSH_HOST}:${REMOTE_STAGE}/memos-s3-backup.timer"

# App compose + env
scp -q "${TWENTY_COMPOSE}" "${SSH_HOST}:${REMOTE_STAGE}/twenty-compose.yml"
scp -q "${TMP_DIR}/twenty.env" "${SSH_HOST}:${REMOTE_STAGE}/twenty.env"
scp -q "${MEMOS_COMPOSE}" "${SSH_HOST}:${REMOTE_STAGE}/memos-compose.yml"
scp -q "${VIKUNJA_COMPOSE}" "${SSH_HOST}:${REMOTE_STAGE}/vikunja-compose.yml"
scp -q "${VIKUNJA_ENV}" "${SSH_HOST}:${REMOTE_STAGE}/vikunja.env"
scp -q "${MOODBOARD_COMPOSE}" "${SSH_HOST}:${REMOTE_STAGE}/moodboard-compose.yml"
scp -q "${MOODBOARD_ENV}" "${SSH_HOST}:${REMOTE_STAGE}/moodboard.env"
scp -q "${INSPIRATION_COMPOSE}" "${SSH_HOST}:${REMOTE_STAGE}/inspiration-compose.yml"
scp -q "${INSPIRATION_ENV}" "${SSH_HOST}:${REMOTE_STAGE}/inspiration.env"
scp -q "${TMP_DIR}/memos.env.s3" "${SSH_HOST}:${REMOTE_STAGE}/memos.env.s3"
scp -q "${GARAGE_COMPOSE}" "${SSH_HOST}:${REMOTE_STAGE}/garage-compose.yml"
scp -q "${GARAGE_CONFIG}" "${SSH_HOST}:${REMOTE_STAGE}/garage-prod.toml"
scp -q "${MIMIFIT_RESOLVER_COMPOSE}" "${SSH_HOST}:${REMOTE_STAGE}/mimifit-signed-url-resolver-compose.yml"
scp -q "${MIMIFIT_RESOLVER_CONTAINERFILE}" "${SSH_HOST}:${REMOTE_STAGE}/mimifit-signed-url-resolver-Containerfile"
scp -q "${MIMIFIT_RESOLVER_PACKAGE_JSON}" "${SSH_HOST}:${REMOTE_STAGE}/mimifit-signed-url-resolver-package.json"
scp -q "${MIMIFIT_RESOLVER_SRC}" "${SSH_HOST}:${REMOTE_STAGE}/mimifit-signed-url-resolver-index.ts"
scp -q "${MIMIFIT_RESOLVER_ENV}" "${SSH_HOST}:${REMOTE_STAGE}/mimifit-signed-url-resolver.env"
scp -q "${PROMPT_LIB_IMG_COMPOSE}" "${SSH_HOST}:${REMOTE_STAGE}/prompt-lib-img-compose.yml"
scp -q "${PROMPT_LIB_IMG_ENV}" "${SSH_HOST}:${REMOTE_STAGE}/prompt-lib-img.env"
scp -q "${IMAGIA_COMPOSE}" "${SSH_HOST}:${REMOTE_STAGE}/imagia-compose.yml"
scp -q "${IMAGIA_ENV}" "${SSH_HOST}:${REMOTE_STAGE}/imagia.env"

# App systemd units
scp -q "${TWENTY_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/twenty.service"
scp -q "${MIMIFIT_RESOLVER_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/mimifit-signed-url-resolver.service"
scp -q "${PROMPT_LIB_IMG_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/prompt-lib-img.service"
scp -q "${IMAGIA_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/imagia.service"

# Restic
scp -q "${TMP_DIR}/restic.env" "${SSH_HOST}:${REMOTE_STAGE}/restic.env"
scp -q "${RESTIC_INIT}" "${SSH_HOST}:${REMOTE_STAGE}/restic-init.sh"
scp -q "${RESTIC_PRUNE}" "${SSH_HOST}:${REMOTE_STAGE}/restic-prune.sh"
scp -q "${RESTIC_PRUNE_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/restic-prune.service"
scp -q "${RESTIC_PRUNE_TMR}" "${SSH_HOST}:${REMOTE_STAGE}/restic-prune.timer"
scp -q "${RESTIC_RESTORE}" "${SSH_HOST}:${REMOTE_STAGE}/restic-restore.sh"
scp -q "${RESTIC_RESTORE_STACK}" "${SSH_HOST}:${REMOTE_STAGE}/restic-restore-stack.sh"
scp -q "${RESTIC_MEMOS_BACKUP}" "${SSH_HOST}:${REMOTE_STAGE}/memos-restic-backup.sh"
scp -q "${RESTIC_VIKUNJA_BACKUP}" "${SSH_HOST}:${REMOTE_STAGE}/vikunja-restic-backup.sh"
scp -q "${RESTIC_MOODBOARD_BACKUP}" "${SSH_HOST}:${REMOTE_STAGE}/moodboard-restic-backup.sh"
scp -q "${RESTIC_INSPIRATION_BACKUP}" "${SSH_HOST}:${REMOTE_STAGE}/inspiration-restic-backup.sh"
scp -q "${RESTIC_TWENTY_BACKUP}" "${SSH_HOST}:${REMOTE_STAGE}/twenty-restic-backup.sh"
scp -q "${RESTIC_GARAGE_BACKUP}" "${SSH_HOST}:${REMOTE_STAGE}/garage-restic-backup.sh"
scp -q "${RESTIC_PROMPT_LIB_IMG_BACKUP}" "${SSH_HOST}:${REMOTE_STAGE}/prompt-lib-img-restic-backup.sh"
scp -q "${RESTIC_IMAGIA_BACKUP}" "${SSH_HOST}:${REMOTE_STAGE}/imagia-restic-backup.sh"
scp -q "${RESTIC_SMOKE_ALL}" "${SSH_HOST}:${REMOTE_STAGE}/restic-smoke-restore-all.sh"
scp -q "${RESTIC_SNAPSHOTS_METRICS}" "${SSH_HOST}:${REMOTE_STAGE}/restic-snapshots-metrics.sh"
scp -q "${RESTIC_SNAPSHOTS_METRICS_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/restic-snapshots-metrics.service"
scp -q "${RESTIC_SNAPSHOTS_METRICS_TMR}" "${SSH_HOST}:${REMOTE_STAGE}/restic-snapshots-metrics.timer"
scp -q "${NODE_EXPORTER_DEFAULT}" "${SSH_HOST}:${REMOTE_STAGE}/prometheus-node-exporter.default"
scp -q "${MEMOS_RESTIC_BACKUP_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/memos-restic-backup.service"
scp -q "${MEMOS_RESTIC_BACKUP_TMR}" "${SSH_HOST}:${REMOTE_STAGE}/memos-restic-backup.timer"
scp -q "${VIKUNJA_RESTIC_BACKUP_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/vikunja-restic-backup.service"
scp -q "${VIKUNJA_RESTIC_BACKUP_TMR}" "${SSH_HOST}:${REMOTE_STAGE}/vikunja-restic-backup.timer"
scp -q "${MOODBOARD_RESTIC_BACKUP_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/moodboard-restic-backup.service"
scp -q "${MOODBOARD_RESTIC_BACKUP_TMR}" "${SSH_HOST}:${REMOTE_STAGE}/moodboard-restic-backup.timer"
scp -q "${INSPIRATION_RESTIC_BACKUP_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/inspiration-restic-backup.service"
scp -q "${INSPIRATION_RESTIC_BACKUP_TMR}" "${SSH_HOST}:${REMOTE_STAGE}/inspiration-restic-backup.timer"
scp -q "${TWENTY_RESTIC_BACKUP_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/twenty-restic-backup.service"
scp -q "${TWENTY_RESTIC_BACKUP_TMR}" "${SSH_HOST}:${REMOTE_STAGE}/twenty-restic-backup.timer"
scp -q "${GARAGE_RESTIC_BACKUP_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/garage-restic-backup.service"
scp -q "${GARAGE_RESTIC_BACKUP_TMR}" "${SSH_HOST}:${REMOTE_STAGE}/garage-restic-backup.timer"
scp -q "${PROMPT_LIB_IMG_RESTIC_BACKUP_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/prompt-lib-img-restic-backup.service"
scp -q "${PROMPT_LIB_IMG_RESTIC_BACKUP_TMR}" "${SSH_HOST}:${REMOTE_STAGE}/prompt-lib-img-restic-backup.timer"
scp -q "${IMAGIA_RESTIC_BACKUP_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/imagia-restic-backup.service"
scp -q "${IMAGIA_RESTIC_BACKUP_TMR}" "${SSH_HOST}:${REMOTE_STAGE}/imagia-restic-backup.timer"

# Twenty backup
scp -q "${TWENTY_BACKUP}" "${SSH_HOST}:${REMOTE_STAGE}/twenty-backup.sh"
scp -q "${TWENTY_BACKUP_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/twenty-backup.service"
scp -q "${TWENTY_BACKUP_TMR}" "${SSH_HOST}:${REMOTE_STAGE}/twenty-backup.timer"
scp -q "${MEMOS_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/memos.service"
scp -q "${VIKUNJA_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/vikunja.service"
scp -q "${MOODBOARD_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/moodboard.service"
scp -q "${INSPIRATION_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/inspiration.service"
scp -q "${GARAGE_SVC}" "${SSH_HOST}:${REMOTE_STAGE}/garage.service"

# Garage bootstrap script
scp -q "${GARAGE_BOOTSTRAP}" "${SSH_HOST}:${REMOTE_STAGE}/garage-bootstrap.sh"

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