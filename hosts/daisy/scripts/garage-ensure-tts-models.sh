#!/usr/bin/env bash
set -euo pipefail

DAISY_HOST="${DAISY_HOST:-daisy}"
CTID="${GARAGE_CTID:-120}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SECRETS_FILE="${ROOT}/hosts/poppy/secrets/poppy.yaml"
BUCKET="tts-models"
KEY_NAME="tts-models-app"

if ! command -v sops >/dev/null 2>&1; then
  echo "[ERROR] sops is required to read ${SECRETS_FILE}" >&2
  exit 1
fi
if ! command -v yq >/dev/null 2>&1; then
  echo "[ERROR] yq is required to read ${SECRETS_FILE}" >&2
  exit 1
fi

TMP_DIR="$(mktemp -d)"
cleanup() { rm -rf "${TMP_DIR}"; }
trap cleanup EXIT

sops -d "${SECRETS_FILE}" > "${TMP_DIR}/poppy.yaml"
ACCESS_KEY_ID="$(yq -r '.apps.tts_models.garage_access_key_id // ""' "${TMP_DIR}/poppy.yaml")"
SECRET_ACCESS_KEY="$(yq -r '.apps.tts_models.garage_secret_access_key // ""' "${TMP_DIR}/poppy.yaml")"
CONFIGURED_BUCKET="$(yq -r '.apps.tts_models.garage_bucket // ""' "${TMP_DIR}/poppy.yaml")"

if [[ "${CONFIGURED_BUCKET}" != "${BUCKET}" ]]; then
  echo "[ERROR] hosts/poppy/secrets/poppy.yaml apps.tts_models.garage_bucket must be ${BUCKET}, got: ${CONFIGURED_BUCKET:-<empty>}" >&2
  exit 1
fi

REMOTE_SCRIPT="$(cat <<'EOS'
set -euo pipefail
G="podman exec garage /garage"
BUCKET="tts-models"
KEY_NAME="tts-models-app"
ACCESS_KEY_ID="${ACCESS_KEY_ID:-}"
SECRET_ACCESS_KEY="${SECRET_ACCESS_KEY:-}"

if $G bucket info "$BUCKET" >/dev/null 2>&1; then
  echo "[OK] bucket $BUCKET already exists"
else
  $G bucket create "$BUCKET" >/dev/null
  echo "[OK] bucket $BUCKET created"
fi

if $G key list 2>/dev/null | grep -q "$KEY_NAME"; then
  echo "[OK] key $KEY_NAME already exists"
elif [[ -n "$ACCESS_KEY_ID" && -n "$SECRET_ACCESS_KEY" ]]; then
  $G key import --yes -n "$KEY_NAME" "$ACCESS_KEY_ID" "$SECRET_ACCESS_KEY" >/dev/null
  echo "[OK] key $KEY_NAME imported from SOPS"
else
  $G key create "$KEY_NAME" >/dev/null
  echo "[WARN] key $KEY_NAME created, but credentials are not stored in SOPS" >&2
  echo "       Retrieve them with: garage key info --show-secret $KEY_NAME" >&2
  exit 2
fi

$G bucket allow --read --write --owner "$BUCKET" --key "$KEY_NAME" >/dev/null
$G bucket info "$BUCKET" | grep -E '^(Bucket:|Size:|Objects:|Global alias:|RWO)'
$G key info "$KEY_NAME" | grep -E '^(Key ID:|Key name:|Secret key:|Validity:)'
EOS
)"

ssh "root@${DAISY_HOST}" \
  "ACCESS_KEY_ID='${ACCESS_KEY_ID}' SECRET_ACCESS_KEY='${SECRET_ACCESS_KEY}' pct exec ${CTID} -- bash -lc $(printf '%q' "${REMOTE_SCRIPT}")"

echo "[OK] Garage bucket ${BUCKET} and key ${KEY_NAME} are ensured."
