#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
REQUIRED_CONFIRMATION="MIMIFIT-POCKETBASE-PROD"
SNAPSHOT="${GARAGE_CERT_SNAPSHOT:-de30958d}"
HOST="${MIMIFIT_HOST:-anemone}"
GARAGE_HOST="${GARAGE_HOST:-root@lotus}"
GARAGE_ENV="${MIMIFIT_POCKETBASE_PROD_S3_ENV:-${XDG_STATE_HOME:-$HOME/.local/state}/mimifit-pocketbase/prod-live/s3.env}"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/mimifit-pocketbase/prod-live"
EVIDENCE="$STATE_DIR/certification.json"
EXPECTED_BUCKET="mimifit-pocketbase-files-prod"
EXPECTED_SHA="431ced6916a2a21a156e38701afe55bbd7f88969fbbfc56d7fe099d47f265460"
EXPECTED_SIZE=68

case "$MODE" in
  dry-run|apply|cleanup) ;;
  *) echo "Usage: $0 [dry-run|apply|cleanup] [${REQUIRED_CONFIRMATION}]" >&2; exit 2 ;;
esac

cat <<EOF_PLAN
Resume MimiFit PocketBase production S3 certification
  PocketBase host: ${HOST}
  Garage host:     ${GARAGE_HOST}
  Garage snapshot: ${SNAPSHOT}
  bucket:          ${EXPECTED_BUCKET}
  evidence:        ${EVIDENCE}

This resume path does not create a new backup. It revalidates the existing
synthetic protected file, finds its exact live Garage block, restores only that
single path from snapshot ${SNAPSHOT} into /tmp, and compares SHA-256 and size.
EOF_PLAN

[[ "$MODE" == dry-run ]] && exit 0
[[ "$CONFIRMATION" == "$REQUIRED_CONFIRMATION" ]] || {
  echo "apply requires exact confirmation: $0 apply $REQUIRED_CONFIRMATION" >&2
  exit 2
}
if [[ "$MODE" == cleanup ]]; then
  [[ -f "$EVIDENCE" ]] || { echo "certification evidence missing" >&2; exit 1; }
  completed_snapshot="$(jq -er .garage_snapshot "$EVIDENCE")"
  [[ "$completed_snapshot" =~ ^[a-f0-9]{8}$ ]] || { echo "invalid certification snapshot id" >&2; exit 1; }
  ssh -o BatchMode=yes "$GARAGE_HOST" "rm -rf '/tmp/mimifit-garage-cert-$completed_snapshot'"
  jq '. + {restore_temp_cleaned:true}' "$EVIDENCE" >"$EVIDENCE.tmp"
  mv "$EVIDENCE.tmp" "$EVIDENCE"
  chmod 600 "$EVIDENCE"
  echo "Temporary Garage certification restore removed."
  exit 0
fi

[[ -f "$GARAGE_ENV" && "$(stat -f '%Lp' "$GARAGE_ENV")" == 600 ]] || {
  echo "missing mode-0600 Garage production credentials" >&2
  exit 1
}
set +u
# shellcheck disable=SC1090
source "$GARAGE_ENV"
set -u
[[ "$GARAGE_BUCKET" == "$EXPECTED_BUCKET" ]]
export AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_DEFAULT_REGION
mkdir -p "$STATE_DIR"
chmod 700 "$STATE_DIR"

echo '[resume] revalidating PocketBase protected fixture' >&2
remote_json="$(tailscale ssh "root@$HOST" \
  "EXPECTED_SHA=$(printf '%q' "$EXPECTED_SHA") EXPECTED_SIZE=$(printf '%q' "$EXPECTED_SIZE") bash -s" <<'REMOTE'
set -euo pipefail
source /etc/mimifit/pocketbase-encryption.env
export MIMIFIT_POCKETBASE_ENCRYPTION_KEY
binary=/opt/mimifit/current/pocketbase
data=/var/lib/mimifit/pb_data
migrations=/opt/mimifit/current/pb_migrations
hooks=/opt/mimifit/current/pb_hooks
admin_email="s3-resume-$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')@example.invalid"
admin_password="Aa9!$(od -An -N32 -tx1 /dev/urandom | tr -d ' \n')"
owner_password="Aa9!$(od -An -N32 -tx1 /dev/urandom | tr -d ' \n')"
work=$(mktemp -d)
response="$work/response"
cleanup() { "$binary" superuser delete "$admin_email" --dir="$data" --migrationsDir="$migrations" --hooksDir="$hooks" --automigrate=false --dev=false --encryptionEnv=MIMIFIT_POCKETBASE_ENCRYPTION_KEY >/dev/null 2>&1 || true; rm -rf "$work"; unset admin_password owner_password; }
trap cleanup EXIT
"$binary" superuser upsert "$admin_email" "$admin_password" --dir="$data" --migrationsDir="$migrations" --hooksDir="$hooks" --automigrate=false --dev=false --encryptionEnv=MIMIFIT_POCKETBASE_ENCRYPTION_KEY >/dev/null
request() { local method=$1 path=$2 auth=${3:-} payload=${4:-}; local args=(-sS --max-time 60 -o "$response" -w '%{http_code}' -X "$method"); [[ -z "$auth" ]] || args+=(-H "Authorization: $auth"); [[ -z "$payload" ]] || args+=(-H 'Content-Type: application/json' --data "$payload"); curl "${args[@]}" "http://127.0.0.1:8090$path"; }
code=$(request POST /api/collections/_superusers/auth-with-password '' "$(jq -nc --arg identity "$admin_email" --arg password "$admin_password" '{identity:$identity,password:$password}')"); [[ "$code" == 200 ]]; admin_token=$(jq -er .token "$response")
code=$(request GET '/api/collections/users/records?perPage=100' "$admin_token"); [[ "$code" == 200 ]]
owner_a_id=$(jq -er '.items[] | select(.email=="s3-cert-owner-a@example.invalid") | .id' "$response")
owner_b_id=$(jq -er '.items[] | select(.email=="s3-cert-owner-b@example.invalid") | .id' "$response")
for id in "$owner_a_id" "$owner_b_id"; do code=$(request PATCH "/api/collections/users/records/$id" "$admin_token" "$(jq -nc --arg password "$owner_password" '{password:$password,passwordConfirm:$password}')"); [[ "$code" == 200 ]]; done
code=$(request GET '/api/collections/exercise_catalog/records?perPage=100' "$admin_token"); [[ "$code" == 200 ]]
record_id=$(jq -er '.items[] | select(.client_id=="prod-s3-certification") | .id' "$response")
filename=$(jq -er '.items[] | select(.client_id=="prod-s3-certification") | .images[0]' "$response")
record_owner=$(jq -er '.items[] | select(.client_id=="prod-s3-certification") | .owner' "$response")
[[ "$record_owner" == "$owner_a_id" ]]
auth_user() { code=$(request POST /api/collections/users/auth-with-password '' "$(jq -nc --arg identity "$1" --arg password "$owner_password" '{identity:$identity,password:$password}')"); [[ "$code" == 200 ]]; jq -er .token "$response"; }
token_a_auth=$(auth_user 's3-cert-owner-a@example.invalid'); token_b_auth=$(auth_user 's3-cert-owner-b@example.invalid')
file_token() { code=$(request POST /api/files/token "$1"); [[ "$code" == 200 ]]; jq -er .token "$response"; }
token_a=$(file_token "$token_a_auth"); token_b=$(file_token "$token_b_auth")
url="http://127.0.0.1:8090/api/files/exercise_catalog/$record_id/$filename"
code=$(curl -sS --max-time 30 -o "$work/original" -w '%{http_code}' "$url?token=$token_a"); [[ "$code" == 200 ]]; [[ "$(stat -c %s "$work/original")" == "$EXPECTED_SIZE" ]]; [[ "$(sha256sum "$work/original" | awk '{print $1}')" == "$EXPECTED_SHA" ]]
code=$(curl -sS --max-time 30 -o "$work/thumb" -w '%{http_code}' "$url?token=$token_a&thumb=160x120f"); [[ "$code" == 200 && -s "$work/thumb" ]]
foreign=$(curl -sS --max-time 30 -o /dev/null -w '%{http_code}' "$url?token=$token_b"); [[ "$foreign" == 404 ]]
backup='prod_s3_certification.zip'; [[ -s "$data/backups/$backup" ]]
jq -nc --arg record_id "$record_id" --arg owner_a_id "$owner_a_id" --arg owner_b_id "$owner_b_id" --arg filename "$filename" --arg sha256 "$EXPECTED_SHA" --argjson size "$EXPECTED_SIZE" --arg backup "$backup" '{record_id:$record_id,owner_a_id:$owner_a_id,owner_b_id:$owner_b_id,filename:$filename,sha256:$sha256,size:$size,pocketbase_backup:$backup,protected_owner_download:true,protected_foreign_denied:true,thumbnail_verified:true,pocketbase_backup_created:true}'
cleanup; trap - EXIT
REMOTE
)"

filename="$(jq -er .filename <<<"$remote_json")"
objects="$(aws --endpoint-url "$GARAGE_S3_ENDPOINT" s3api list-objects-v2 --bucket "$GARAGE_BUCKET" --output json)"
object_key="$(jq -er --arg filename "$filename" '.Contents[] | select(.Key | endswith("/"+$filename)) | .Key' <<<"$objects")"
tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT
aws --endpoint-url "$GARAGE_S3_ENDPOINT" s3api get-object --bucket "$GARAGE_BUCKET" --key "$object_key" "$tmp_dir/live-object" >/dev/null
[[ "$(stat -f %z "$tmp_dir/live-object")" == "$EXPECTED_SIZE" ]]
[[ "$(shasum -a 256 "$tmp_dir/live-object" | awk '{print $1}')" == "$EXPECTED_SHA" ]]

echo "[resume] restoring only the matching Garage block from $SNAPSHOT" >&2
restore_json="$(ssh -o BatchMode=yes "$GARAGE_HOST" \
  "SNAPSHOT=$(printf '%q' "$SNAPSHOT") EXPECTED_SHA=$(printf '%q' "$EXPECTED_SHA") EXPECTED_SIZE=$(printf '%q' "$EXPECTED_SIZE") bash -s" <<'REMOTE'
set -euo pipefail
source_root=/opt/daisy-apps/garage/data
match_json="$(python3 - "$source_root" <<'PY'
import base64, json, os, sys
root = sys.argv[1]
needle = base64.b64decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=')
for directory, _, files in os.walk(root):
    for name in files:
        path = os.path.join(directory, name)
        try:
            with open(path, 'rb') as handle:
                data = handle.read()
        except OSError:
            continue
        offset = data.find(needle)
        if offset >= 0:
            print(json.dumps({'path': path, 'offset': offset}))
            raise SystemExit(0)
raise SystemExit('matching live Garage object bytes not found')
PY
)"
match="$(jq -er .path <<<"$match_json")"
offset="$(jq -er .offset <<<"$match_json")"
restore="/tmp/mimifit-garage-cert-$SNAPSHOT"
rm -rf "$restore"; mkdir -p "$restore" /root/.cache/restic-certification
if ! timeout 600 env HOME=/root XDG_CACHE_HOME=/root/.cache/restic-certification RESTIC_PASSWORD_FILE=/root/.config/restic/password \
  restic restore "$SNAPSHOT" --repo rclone:gdrive_capsule:garage --no-lock --include "$match" --target "$restore" >/dev/null; then
  echo 'targeted Garage restore failed or exceeded 600 seconds' >&2
  exit 1
fi
restored="$restore$match"
[[ -f "$restored" ]]
python3 - "$restored" "$offset" "$EXPECTED_SIZE" "$EXPECTED_SHA" <<'PY'
import hashlib, sys
path, offset, size, expected = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4]
with open(path, 'rb') as handle:
    handle.seek(offset)
    recovered = handle.read(size)
if len(recovered) != size or hashlib.sha256(recovered).hexdigest() != expected:
    raise SystemExit('restored Garage object bytes differ')
PY
jq -nc --arg snapshot "$SNAPSHOT" --arg live_file "$match" --argjson offset "$offset" --arg restored_file "$restored" '{garage_snapshot:$snapshot,garage_live_file:$live_file,garage_live_offset:$offset,garage_restored_file:$restored_file,garage_restored_bytes_verified:true}'
REMOTE
)"

jq -n --arg generated_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg bucket "$GARAGE_BUCKET" --arg object_key "$object_key" --argjson remote "$remote_json" --argjson restore "$restore_json" '$remote + $restore + {generated_at:$generated_at,status:"passed",bucket:$bucket,object_key:$object_key,garage_live_bytes_verified:true,cleanup_complete:false,bucket_empty:false}' >"$EVIDENCE"
chmod 600 "$EVIDENCE"
rm -rf "$tmp_dir"; trap - EXIT
jq '{status,bucket,garage_snapshot,protected_owner_download,protected_foreign_denied,thumbnail_verified,garage_live_bytes_verified,garage_restored_bytes_verified,pocketbase_backup_created}' "$EVIDENCE"
