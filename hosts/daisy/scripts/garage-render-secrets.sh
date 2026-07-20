#!/usr/bin/env bash
set -euo pipefail

DAISY_HOST="${DAISY_HOST:-daisy}"
CTID="${GARAGE_CTID:-120}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SECRETS_FILE="${ROOT}/hosts/poppy/secrets/poppy.yaml"
TEMPLATE="${ROOT}/hosts/daisy/apps/garage/garage-prod.toml.template"
TMP_DIR="$(mktemp -d)"
cleanup() { rm -rf "${TMP_DIR}"; }
trap cleanup EXIT

sops -d "${SECRETS_FILE}" > "${TMP_DIR}/poppy.yaml"
cp "${TEMPLATE}" "${TMP_DIR}/garage-prod.toml"

RPC_SECRET="$(yq -r '.apps.garage.rpc_secret' "${TMP_DIR}/poppy.yaml")"
ADMIN_TOKEN="$(yq -r '.apps.garage.admin_token' "${TMP_DIR}/poppy.yaml")"
METRICS_TOKEN="$(yq -r '.apps.garage.metrics_token' "${TMP_DIR}/poppy.yaml")"
RESTIC_PASSWORD="$(yq -r '.apps.restic.password' "${TMP_DIR}/poppy.yaml")"
RCLONE_TOKEN="$(yq -r '.rclone.gdrive_capsule.token_json' "${TMP_DIR}/poppy.yaml")"
RCLONE_ROOT="$(yq -r '.rclone.gdrive_capsule.root_folder_id' "${TMP_DIR}/poppy.yaml")"

python3 - "${TMP_DIR}/garage-prod.toml" "${RPC_SECRET}" "${ADMIN_TOKEN}" "${METRICS_TOKEN}" <<'PY'
import sys
path, rpc, admin, metrics = sys.argv[1:]
text = open(path).read()
text = text.replace('{{RPC_SECRET}}', rpc).replace('{{ADMIN_TOKEN}}', admin).replace('{{METRICS_TOKEN}}', metrics)
open(path, 'w').write(text)
PY

cat > "${TMP_DIR}/rclone.conf" <<EOF
[gdrive_capsule]
type = drive
scope = drive
token = ${RCLONE_TOKEN}
team_drive =
root_folder_id = ${RCLONE_ROOT}
EOF
printf '%s\n' "${RESTIC_PASSWORD}" > "${TMP_DIR}/restic-password"

scp "${TMP_DIR}/garage-prod.toml" "root@${DAISY_HOST}:/tmp/garage-prod.toml" >/dev/null
scp "${TMP_DIR}/rclone.conf" "root@${DAISY_HOST}:/tmp/garage-rclone.conf" >/dev/null
scp "${TMP_DIR}/restic-password" "root@${DAISY_HOST}:/tmp/garage-restic-password" >/dev/null
ssh "root@${DAISY_HOST}" "pct exec ${CTID} -- mkdir -p /opt/daisy-apps/garage /root/.config/rclone /root/.config/restic && pct push ${CTID} /tmp/garage-prod.toml /opt/daisy-apps/garage/garage-prod.toml && pct push ${CTID} /tmp/garage-rclone.conf /root/.config/rclone/rclone.conf && pct push ${CTID} /tmp/garage-restic-password /root/.config/restic/password && rm -f /tmp/garage-prod.toml /tmp/garage-rclone.conf /tmp/garage-restic-password && pct exec ${CTID} -- chmod 600 /opt/daisy-apps/garage/garage-prod.toml /root/.config/rclone/rclone.conf /root/.config/restic/password"

echo "Garage secrets/config rendered to CT ${CTID} on ${DAISY_HOST}."
