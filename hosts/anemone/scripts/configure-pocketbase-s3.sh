#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
REQUIRED_CONFIRMATION="MIMIFIT-POCKETBASE-PROD"
HOST="${MIMIFIT_HOST:-anemone}"
EXPECTED_ENDPOINT="https://host.tailnet.example"
EXPECTED_BUCKET="mimifit-pocketbase-files-prod"
SERVICE="mimifit-pocketbase.service"
MIGRATION="1785167751_sparse_catalog_media.js"

case "$MODE" in
  dry-run|apply|check) ;;
  *) echo "Usage: $0 [dry-run|apply|check] [${REQUIRED_CONFIRMATION}]" >&2; exit 2 ;;
esac

print_plan() {
  cat <<EOF_PLAN
Anemone PocketBase production S3 configuration plan
  host:             ${HOST}
  service:          ${SERVICE}
  endpoint:         ${EXPECTED_ENDPOINT}
  bucket:           ${EXPECTED_BUCKET}
  required schema:  ${MIGRATION}
  encryption env:   /etc/mimifit/pocketbase-encryption.env
  S3 secret source: /root/.config/mimifit/pocketbase-s3.env

Apply requires the exact confirmation ${REQUIRED_CONFIRMATION}. It first creates
a fresh encrypted PocketBase Restic snapshot, then uses a temporary loopback-only
superuser to update PocketBase settings. The account is deleted before exit.
No application user, personal record, media object or canonical cutover is created.
EOF_PLAN
}

if [[ "$MODE" == dry-run ]]; then
  print_plan
  exit 0
fi

# shellcheck disable=SC2016
remote_check='set -euo pipefail
service="mimifit-pocketbase.service"
migration="1785167751_sparse_catalog_media.js"
systemctl is-active --quiet "$service"
test -f /etc/mimifit/pocketbase-encryption.env
test "$(stat -c %U:%G:%a /etc/mimifit/pocketbase-encryption.env)" = root:root:600
test -f /root/.config/mimifit/pocketbase-s3.env
test "$(stat -c %U:%G:%a /root/.config/mimifit/pocketbase-s3.env)" = root:root:600
systemctl cat "$service" | grep -Fq "EnvironmentFile=/etc/mimifit/pocketbase-encryption.env"
systemctl cat "$service" | grep -Fq -- "--encryptionEnv=MIMIFIT_POCKETBASE_ENCRYPTION_KEY"
test -f "/opt/mimifit/current/pb_migrations/$migration"
test "$(sqlite3 /var/lib/mimifit/pb_data/data.db "SELECT count(*) FROM _migrations WHERE file='"'"'$migration'"'"';")" = 1
curl -fsS --max-time 10 http://127.0.0.1:8090/api/health >/dev/null
curl -sS --max-time 10 -o /dev/null -w "%{http_code}" https://host.tailnet.example/ | grep -Eq "^(400|403)$"'

if [[ "$MODE" == check ]]; then
  tailscale ssh "root@$HOST" "$remote_check"
  echo "Anemone PocketBase S3 prerequisites are healthy."
  exit 0
fi

[[ "$CONFIRMATION" == "$REQUIRED_CONFIRMATION" ]] || {
  echo "apply requires exact confirmation: $0 apply $REQUIRED_CONFIRMATION" >&2
  exit 2
}
print_plan

tailscale ssh "root@$HOST" "$remote_check"

tailscale ssh "root@$HOST" \
  "EXPECTED_ENDPOINT=$(printf '%q' "$EXPECTED_ENDPOINT") EXPECTED_BUCKET=$(printf '%q' "$EXPECTED_BUCKET") SERVICE=$(printf '%q' "$SERVICE") bash -s" <<'REMOTE'
set -euo pipefail

source /etc/mimifit/pocketbase-encryption.env
source /root/.config/mimifit/pocketbase-s3.env
export MIMIFIT_POCKETBASE_ENCRYPTION_KEY
[[ "$MIMIFIT_POCKETBASE_S3_ENDPOINT" == "$EXPECTED_ENDPOINT" ]]
[[ "$MIMIFIT_POCKETBASE_S3_BUCKET" == "$EXPECTED_BUCKET" ]]
[[ ${#MIMIFIT_POCKETBASE_ENCRYPTION_KEY} == 32 ]]
[[ "$MIMIFIT_POCKETBASE_S3_ACCESS_KEY_ID" =~ ^GK[[:alnum:]]{24}$ ]]
[[ "$MIMIFIT_POCKETBASE_S3_SECRET_ACCESS_KEY" =~ ^[[:alnum:]]{64}$ ]]

backup_service="mimifit-restic-backup.service"
systemctl is-enabled --quiet mimifit-restic-backup.timer
systemctl is-active --quiet mimifit-restic-backup.timer
! systemctl is-active --quiet "$backup_service"
previous_snapshot="$(jq -r '.id // ""' /var/lib/mimifit-backup/last-success.json 2>/dev/null || true)"
systemctl start "$backup_service"
[[ "$(systemctl show -p Result --value "$backup_service")" == success ]]
current_snapshot="$(jq -er '.id' /var/lib/mimifit-backup/last-success.json)"
[[ -n "$current_snapshot" && "$current_snapshot" != "$previous_snapshot" ]]

binary=/opt/mimifit/current/pocketbase
data_dir=/var/lib/mimifit/pb_data
migrations=/opt/mimifit/current/pb_migrations
hooks=/opt/mimifit/current/pb_hooks
admin_email="s3-bootstrap-$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')@example.invalid"
admin_password="Aa9!$(od -An -N32 -tx1 /dev/urandom | tr -d ' \n')"
response="$(mktemp)"
cleanup() {
  "$binary" superuser delete "$admin_email" --dir="$data_dir" --migrationsDir="$migrations" --hooksDir="$hooks" --automigrate=false --dev=false --encryptionEnv=MIMIFIT_POCKETBASE_ENCRYPTION_KEY >/dev/null 2>&1 || true
  rm -f "$response"
  unset admin_password MIMIFIT_POCKETBASE_S3_SECRET_ACCESS_KEY MIMIFIT_POCKETBASE_S3_ACCESS_KEY_ID
}
trap cleanup EXIT

"$binary" superuser upsert "$admin_email" "$admin_password" --dir="$data_dir" --migrationsDir="$migrations" --hooksDir="$hooks" --automigrate=false --dev=false --encryptionEnv=MIMIFIT_POCKETBASE_ENCRYPTION_KEY >/dev/null
payload="$(jq -nc --arg identity "$admin_email" --arg password "$admin_password" '{identity:$identity,password:$password}')"
code="$(curl -sS --max-time 15 -o "$response" -w '%{http_code}' -H 'Content-Type: application/json' --data "$payload" http://127.0.0.1:8090/api/collections/_superusers/auth-with-password)"
[[ "$code" == 200 ]]
token="$(jq -er '.token' "$response")"
settings="$(jq -nc \
  --arg bucket "$MIMIFIT_POCKETBASE_S3_BUCKET" \
  --arg endpoint "$MIMIFIT_POCKETBASE_S3_ENDPOINT" \
  --arg access "$MIMIFIT_POCKETBASE_S3_ACCESS_KEY_ID" \
  --arg secret "$MIMIFIT_POCKETBASE_S3_SECRET_ACCESS_KEY" \
  '{s3:{enabled:true,bucket:$bucket,region:"garage",endpoint:$endpoint,accessKey:$access,secret:$secret,forcePathStyle:true}}')"
code="$(curl -sS --max-time 30 -o "$response" -w '%{http_code}' -X PATCH -H "Authorization: $token" -H 'Content-Type: application/json' --data "$settings" http://127.0.0.1:8090/api/settings)"
[[ "$code" == 200 ]] || { cat "$response" >&2; exit 1; }
jq -e --arg bucket "$EXPECTED_BUCKET" --arg endpoint "$EXPECTED_ENDPOINT" '.s3.enabled == true and .s3.bucket == $bucket and .s3.endpoint == $endpoint and .s3.forcePathStyle == true' "$response" >/dev/null

# A successful settings save with the encryption environment rewrites the
# settings database value as ciphertext rather than plaintext JSON.
settings_value="$(sqlite3 "$data_dir/data.db" "SELECT value FROM _params WHERE key='settings';")"
! jq -e . >/dev/null 2>&1 <<<"$settings_value"

cleanup
trap - EXIT
[[ "$(sqlite3 "$data_dir/data.db" "SELECT count(*) FROM _superusers WHERE email LIKE 's3-bootstrap-%@example.invalid';")" == 0 ]]
echo "PocketBase production S3 settings enabled with encrypted-at-rest settings."
REMOTE

tailscale ssh "root@$HOST" "$remote_check"
echo "Anemone PocketBase production S3 configuration completed."
