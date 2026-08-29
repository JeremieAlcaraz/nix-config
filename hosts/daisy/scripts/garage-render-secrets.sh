#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-dry-run}"
case "$MODE" in dry-run|apply) ;; *) echo "Usage: garage-render-secrets.sh [dry-run|apply]" >&2; exit 2 ;; esac
DAISY_HOST="${DAISY_HOST:-daisy}"
CTID="${GARAGE_CTID:-120}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SECRETS_FILE="${GARAGE_SECRETS_FILE:-$ROOT/hosts/poppy/secrets/poppy.yaml}"
APP_DIR="$("$ROOT/hosts/daisy/scripts/resolve-app-dir.sh" garage lotus)"
TEMPLATE="$APP_DIR/garage-prod.toml.template"
cat <<EOF
Garage secret rendering plan
  target: $DAISY_HOST / CT $CTID (lotus)
  source: $SECRETS_FILE (SOPS encrypted)
  destinations: Garage config, thumbnail worker env, rclone config and Restic password (0600)
EOF
if [[ "$MODE" == dry-run ]]; then
  echo "DRY RUN: no secret was decrypted, printed or transferred."
  exit 0
fi
for command in sops yq python3 scp ssh; do command -v "$command" >/dev/null || { echo "missing command: $command" >&2; exit 1; }; done
[[ -f "$SECRETS_FILE" && -f "$TEMPLATE" ]] || { echo "missing encrypted secrets or Garage template" >&2; exit 1; }
TMP_DIR="$(mktemp -d)"; chmod 0700 "$TMP_DIR"
remote_stage="/tmp/garage-secrets.$$"
cleanup() { rm -rf "$TMP_DIR"; ssh -o BatchMode=yes "root@$DAISY_HOST" "rm -rf '$remote_stage'" >/dev/null 2>&1 || true; }
trap cleanup EXIT
sops -d "$SECRETS_FILE" > "$TMP_DIR/poppy.yaml"; chmod 0600 "$TMP_DIR/poppy.yaml"
cp "$TEMPLATE" "$TMP_DIR/garage-prod.toml"
RPC_SECRET="$(yq -r '.apps.garage.rpc_secret' "$TMP_DIR/poppy.yaml")"
ADMIN_TOKEN="$(yq -r '.apps.garage.admin_token' "$TMP_DIR/poppy.yaml")"
METRICS_TOKEN="$(yq -r '.apps.garage.metrics_token' "$TMP_DIR/poppy.yaml")"
THUMBNAIL_ACCESS_KEY_ID="$(yq -r '.apps.garage.thumbnail_worker_access_key_id' "$TMP_DIR/poppy.yaml")"
THUMBNAIL_SECRET_ACCESS_KEY="$(yq -r '.apps.garage.thumbnail_worker_secret_access_key' "$TMP_DIR/poppy.yaml")"
RESTIC_PASSWORD="$(yq -r '.apps.restic.password' "$TMP_DIR/poppy.yaml")"
RCLONE_TOKEN="$(yq -r '.rclone.gdrive_capsule.token_json' "$TMP_DIR/poppy.yaml")"
RCLONE_ROOT="$(yq -r '.rclone.gdrive_capsule.root_folder_id' "$TMP_DIR/poppy.yaml")"
python3 - "$TMP_DIR/garage-prod.toml" "$RPC_SECRET" "$ADMIN_TOKEN" "$METRICS_TOKEN" <<'PY'
import sys
path, rpc, admin, metrics = sys.argv[1:]
text = open(path).read().replace('{{RPC_SECRET}}', rpc).replace('{{ADMIN_TOKEN}}', admin).replace('{{METRICS_TOKEN}}', metrics)
open(path, 'w').write(text)
PY
cat > "$TMP_DIR/rclone.conf" <<EOF
[gdrive_capsule]
type = drive
scope = drive
token = ${RCLONE_TOKEN}
team_drive =
root_folder_id = ${RCLONE_ROOT}
EOF
python3 - "$TMP_DIR/thumbnail-worker.env" "$THUMBNAIL_ACCESS_KEY_ID" "$THUMBNAIL_SECRET_ACCESS_KEY" <<'PY'
import shlex, sys
path, access_key, secret_key = sys.argv[1:]
values = {
    "S3_ENDPOINT": "http://127.0.0.1:3900",
    "S3_REGION": "garage",
    "S3_ACCESS_KEY_ID": access_key,
    "S3_SECRET_ACCESS_KEY": secret_key,
    "GARAGE_THUMBNAIL_BUCKETS": "memos,twenty,mimifit-media,inspiration,imagia,brand,j12z-assets,social-media-factory-assets",
    "GARAGE_THUMBNAIL_INTERVAL_SECONDS": "300",
    "GARAGE_THUMBNAIL_MAX_DIMENSION": "512",
    "GARAGE_THUMBNAIL_QUALITY": "75",
    "GARAGE_THUMBNAIL_PREFIX": "_thumbs",
    "GARAGE_THUMBNAIL_OVERWRITE": "0",
}
with open(path, "w", encoding="utf-8") as handle:
    for key, value in values.items():
        handle.write(f"{key}={shlex.quote(value)}\n")
PY
printf '%s\n' "$RESTIC_PASSWORD" > "$TMP_DIR/restic-password"
chmod 0600 "$TMP_DIR/garage-prod.toml" "$TMP_DIR/thumbnail-worker.env" "$TMP_DIR/rclone.conf" "$TMP_DIR/restic-password"
ssh -o BatchMode=yes "root@$DAISY_HOST" "umask 077; mkdir -p '$remote_stage'"
scp -q -p "$TMP_DIR/garage-prod.toml" "$TMP_DIR/thumbnail-worker.env" "$TMP_DIR/rclone.conf" "$TMP_DIR/restic-password" "root@$DAISY_HOST:$remote_stage/"
ssh -o BatchMode=yes "root@$DAISY_HOST" "pct exec '$CTID' -- mkdir -p /opt/daisy-apps/garage /root/.config/rclone /root/.config/restic; pct push '$CTID' '$remote_stage/garage-prod.toml' /opt/daisy-apps/garage/garage-prod.toml; pct push '$CTID' '$remote_stage/thumbnail-worker.env' /opt/daisy-apps/garage/thumbnail-worker.env; pct push '$CTID' '$remote_stage/rclone.conf' /root/.config/rclone/rclone.conf; pct push '$CTID' '$remote_stage/restic-password' /root/.config/restic/password; pct exec '$CTID' -- chmod 600 /opt/daisy-apps/garage/garage-prod.toml /opt/daisy-apps/garage/thumbnail-worker.env /root/.config/rclone/rclone.conf /root/.config/restic/password"
echo "Garage secrets/config rendered from local ephemeral files to CT $CTID."
