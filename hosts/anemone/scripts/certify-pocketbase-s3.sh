#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
REQUIRED_CONFIRMATION="MIMIFIT-POCKETBASE-PROD"
HOST="${MIMIFIT_HOST:-anemone}"
GARAGE_HOST="${GARAGE_HOST:-root@lotus}"
GARAGE_ENV="${MIMIFIT_POCKETBASE_PROD_S3_ENV:-${XDG_STATE_HOME:-$HOME/.local/state}/mimifit-pocketbase/prod-live/s3.env}"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/mimifit-pocketbase/prod-live"
EVIDENCE="$STATE_DIR/certification.json"
EXPECTED_BUCKET="mimifit-pocketbase-files-prod"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
GARAGE_CT_HOST="${GARAGE_HOST#root@}"
GARAGE_BACKUP_MAX_WAIT="${MIMIFIT_GARAGE_BACKUP_MAX_WAIT:-1800}"
[[ "$GARAGE_BACKUP_MAX_WAIT" =~ ^[0-9]+$ ]] || { echo 'MIMIFIT_GARAGE_BACKUP_MAX_WAIT must be a non-negative integer' >&2; exit 2; }

case "$MODE" in
  dry-run|apply|cleanup|check) ;;
  *) echo "Usage: $0 [dry-run|apply|cleanup|check] [${REQUIRED_CONFIRMATION}]" >&2; exit 2 ;;
esac

print_plan() {
  cat <<EOF_PLAN
MimiFit PocketBase production S3 certification plan
  PocketBase host: ${HOST} (loopback API only)
  Garage host:     ${GARAGE_HOST}
  bucket:          ${EXPECTED_BUCKET}
  evidence:        ${EVIDENCE} (0600)
  backup max wait: ${GARAGE_BACKUP_MAX_WAIT}s (timeout leaves systemd backup running)

Apply creates two synthetic users and one synthetic custom catalogue record with
a tiny PNG. It verifies protected original/thumbnail access for owner A, denial
for owner B, direct Garage byte integrity, a fresh Garage Restic snapshot, a
non-destructive restore into /tmp, and the byte-identical object block. Cleanup
removes the synthetic record/users/backup and requires the bucket to become empty.
No personal data, Android synchronization or canonical cutover is involved.
EOF_PLAN
}

require_confirmation() {
  [[ "$CONFIRMATION" == "$REQUIRED_CONFIRMATION" ]] || {
    echo "$MODE requires exact confirmation: $0 $MODE $REQUIRED_CONFIRMATION" >&2
    exit 2
  }
}

if [[ "$MODE" == dry-run ]]; then print_plan; exit 0; fi

[[ -f "$GARAGE_ENV" && "$(stat -f '%Lp' "$GARAGE_ENV")" == 600 ]] || {
  echo "missing mode-0600 Garage production credentials: $GARAGE_ENV" >&2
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

if [[ "$MODE" == check ]]; then
  [[ -f "$EVIDENCE" && "$(stat -f '%Lp' "$EVIDENCE")" == 600 ]]
  jq -e '.status == "passed" and .protected_owner_download and .protected_foreign_denied and .thumbnail_verified and .garage_live_bytes_verified and .garage_restored_bytes_verified and .pocketbase_backup_created' "$EVIDENCE" >/dev/null
  echo "MimiFit PocketBase production S3 certification evidence is valid."
  exit 0
fi

require_confirmation

if [[ "$MODE" == cleanup ]]; then
  [[ -f "$EVIDENCE" ]] || { echo "certification evidence missing" >&2; exit 1; }
  record_id="$(jq -er .record_id "$EVIDENCE")"
  owner_a_id="$(jq -er .owner_a_id "$EVIDENCE")"
  owner_b_id="$(jq -er .owner_b_id "$EVIDENCE")"
  backup_name="$(jq -er .pocketbase_backup "$EVIDENCE")"
  tailscale ssh "root@$HOST" \
    "RECORD_ID=$(printf '%q' "$record_id") OWNER_A_ID=$(printf '%q' "$owner_a_id") OWNER_B_ID=$(printf '%q' "$owner_b_id") BACKUP_NAME=$(printf '%q' "$backup_name") bash -s" <<'REMOTE'
set -euo pipefail
source /etc/mimifit/pocketbase-encryption.env
export MIMIFIT_POCKETBASE_ENCRYPTION_KEY
binary=/opt/mimifit/current/pocketbase
data=/var/lib/mimifit/pb_data
migrations=/opt/mimifit/current/pb_migrations
hooks=/opt/mimifit/current/pb_hooks
email="s3-cleanup-$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')@example.invalid"
password="Aa9!$(od -An -N32 -tx1 /dev/urandom | tr -d ' \n')"
response=$(mktemp)
cleanup_admin() { "$binary" superuser delete "$email" --dir="$data" --migrationsDir="$migrations" --hooksDir="$hooks" --automigrate=false --dev=false --encryptionEnv=MIMIFIT_POCKETBASE_ENCRYPTION_KEY >/dev/null 2>&1 || true; rm -f "$response"; unset password; }
trap cleanup_admin EXIT
"$binary" superuser upsert "$email" "$password" --dir="$data" --migrationsDir="$migrations" --hooksDir="$hooks" --automigrate=false --dev=false --encryptionEnv=MIMIFIT_POCKETBASE_ENCRYPTION_KEY >/dev/null
curl_json() { local method=$1 path=$2 payload=${3:-}; local args=(-sS --max-time 30 -o "$response" -w '%{http_code}' -X "$method"); [[ -z "$payload" ]] || args+=(-H 'Content-Type: application/json' --data "$payload"); [[ -z "${token:-}" ]] || args+=(-H "Authorization: $token"); curl "${args[@]}" "http://127.0.0.1:8090$path"; }
code=$(curl_json POST /api/collections/_superusers/auth-with-password "$(jq -nc --arg identity "$email" --arg password "$password" '{identity:$identity,password:$password}')"); [[ "$code" == 200 ]]; token=$(jq -er .token "$response")
for target in "exercise_catalog/records/$RECORD_ID" "users/records/$OWNER_A_ID" "users/records/$OWNER_B_ID"; do code=$(curl_json DELETE "/api/collections/$target"); [[ "$code" == 204 || "$code" == 404 ]]; done
code=$(curl_json DELETE "/api/backups/$BACKUP_NAME"); [[ "$code" == 204 || "$code" == 404 ]]
cleanup_admin; trap - EXIT
REMOTE
  for _ in $(seq 1 40); do
    # shellcheck disable=SC2016
    count="$(aws --endpoint-url "$GARAGE_S3_ENDPOINT" s3api list-objects-v2 --bucket "$GARAGE_BUCKET" --query 'length(Contents || `[]`)' --output text)"
    [[ "$count" == 0 ]] && break
    sleep .5
  done
  [[ "$count" == 0 ]] || { echo "production bucket is not empty after cleanup" >&2; exit 1; }
  jq '. + {cleanup_complete:true,bucket_empty:true}' "$EVIDENCE" >"$EVIDENCE.tmp"
  mv "$EVIDENCE.tmp" "$EVIDENCE"
  chmod 600 "$EVIDENCE"
  echo "Synthetic PocketBase/Garage certification fixtures removed."
  exit 0
fi

print_plan
# shellcheck disable=SC2016
existing_json="$(aws --endpoint-url "$GARAGE_S3_ENDPOINT" s3api list-objects-v2 --bucket "$GARAGE_BUCKET" --output json)"
existing="$(jq '(.Contents // []) | length' <<<"$existing_json")"
if [[ "$existing" != 0 ]]; then
  jq -e 'all((.Contents // [])[]; .Key | contains("cert_"))' <<<"$existing_json" >/dev/null || {
    echo "production bucket contains non-certification objects" >&2
    exit 1
  }
  echo "Resuming after an interrupted synthetic certification run." >&2
fi

echo "[certification] seeding PocketBase protected fixture" >&2
remote_json="$(tailscale ssh "root@$HOST" bash -s <<'REMOTE'
set -euo pipefail
source /etc/mimifit/pocketbase-encryption.env
export MIMIFIT_POCKETBASE_ENCRYPTION_KEY
binary=/opt/mimifit/current/pocketbase
data=/var/lib/mimifit/pb_data
migrations=/opt/mimifit/current/pb_migrations
hooks=/opt/mimifit/current/pb_hooks
admin_email="s3-cert-admin-$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')@example.invalid"
admin_password="Aa9!$(od -An -N32 -tx1 /dev/urandom | tr -d ' \n')"
owner_a_email="s3-cert-owner-a@example.invalid"
owner_b_email="s3-cert-owner-b@example.invalid"
owner_password="Aa9!$(od -An -N32 -tx1 /dev/urandom | tr -d ' \n')"
work=$(mktemp -d)
response="$work/response"
stage=bootstrap
cleanup() { local rc=$?; [[ "$rc" == 0 ]] || echo "remote certification failed at stage: $stage" >&2; "$binary" superuser delete "$admin_email" --dir="$data" --migrationsDir="$migrations" --hooksDir="$hooks" --automigrate=false --dev=false --encryptionEnv=MIMIFIT_POCKETBASE_ENCRYPTION_KEY >/dev/null 2>&1 || true; rm -rf "$work"; unset admin_password owner_password; }
trap cleanup EXIT
stage=temporary-superuser
"$binary" superuser upsert "$admin_email" "$admin_password" --dir="$data" --migrationsDir="$migrations" --hooksDir="$hooks" --automigrate=false --dev=false --encryptionEnv=MIMIFIT_POCKETBASE_ENCRYPTION_KEY >/dev/null
request() { local method=$1 path=$2 auth=${3:-} payload=${4:-}; local args=(-sS --max-time 60 -o "$response" -w '%{http_code}' -X "$method"); [[ -z "$auth" ]] || args+=(-H "Authorization: $auth"); [[ -z "$payload" ]] || args+=(-H 'Content-Type: application/json' --data "$payload"); curl "${args[@]}" "http://127.0.0.1:8090$path"; }
stage=admin-authentication
code=$(request POST /api/collections/_superusers/auth-with-password '' "$(jq -nc --arg identity "$admin_email" --arg password "$admin_password" '{identity:$identity,password:$password}')"); [[ "$code" == 200 ]]; admin_token=$(jq -er .token "$response")
create_user() { local email=$1; code=$(request POST /api/collections/users/records "$admin_token" "$(jq -nc --arg email "$email" --arg password "$owner_password" '{email:$email,password:$password,passwordConfirm:$password,verified:true}')"); [[ "$code" == 200 ]]; jq -er .id "$response"; }
# Remove stale synthetic users from an interrupted run.
stage=stale-fixture-cleanup
for email in "$owner_a_email" "$owner_b_email"; do
  filter=$(python3 -c 'import urllib.parse,sys; print(urllib.parse.quote("email=\""+sys.argv[1]+"\""))' "$email")
  code=$(request GET "/api/collections/users/records?perPage=1&filter=$filter" "$admin_token"); [[ "$code" == 200 ]]; stale=$(jq -r '.items[0].id // ""' "$response"); [[ -z "$stale" ]] || { code=$(request DELETE "/api/collections/users/records/$stale" "$admin_token"); [[ "$code" == 204 ]]; }
done
stage=user-creation
owner_a_id=$(create_user "$owner_a_email"); owner_b_id=$(create_user "$owner_b_email")
auth_user() { code=$(request POST /api/collections/users/auth-with-password '' "$(jq -nc --arg identity "$1" --arg password "$owner_password" '{identity:$identity,password:$password}')"); [[ "$code" == 200 ]]; jq -er .token "$response"; }
owner_a_token=$(auth_user "$owner_a_email"); owner_b_token=$(auth_user "$owner_b_email")
base64 -d >"$work/cert.png" <<'PNG'
iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=
PNG
sha=$(sha256sum "$work/cert.png" | awk '{print $1}'); size=$(stat -c %s "$work/cert.png")
manifest=$(jq -nc --arg sha "$sha" --argjson size "$size" '[{position:0,sha256:$sha,size:$size,mime:"image/png",origin:"synthetic",original_name:"cert.png"}]')
stage=record-and-file-upload
code=$(curl -sS --max-time 60 -o "$response" -w '%{http_code}' -X POST -H "Authorization: $owner_a_token" \
  -F "owner=$owner_a_id" -F 'client_id=prod-s3-certification' -F 'name=Production S3 certification' \
  -F 'level=beginner' -F 'category=strength' -F 'is_custom=true' -F 'source=custom' \
  -F 'translations={}' -F "image_manifest=$manifest" -F "images=@$work/cert.png;type=image/png" \
  http://127.0.0.1:8090/api/collections/exercise_catalog/records); [[ "$code" == 200 ]]
record_id=$(jq -er .id "$response"); filename=$(jq -er '.images[0]' "$response")
file_token() { code=$(request POST /api/files/token "$1"); [[ "$code" == 200 ]]; jq -er .token "$response"; }
stage=file-token-creation
token_a=$(file_token "$owner_a_token"); token_b=$(file_token "$owner_b_token")
stage=protected-file-download
base_file="http://127.0.0.1:8090/api/files/exercise_catalog/$record_id/$filename"
code=$(curl -sS --max-time 30 -o "$work/download" -w '%{http_code}' "$base_file?token=$token_a"); [[ "$code" == 200 ]]; [[ "$(sha256sum "$work/download" | awk '{print $1}')" == "$sha" ]]
code=$(curl -sS --max-time 30 -o "$work/thumb" -w '%{http_code}' "$base_file?token=$token_a&thumb=160x120f"); [[ "$code" == 200 && -s "$work/thumb" ]]
stage=foreign-file-denial
foreign_code=$(curl -sS --max-time 30 -o /dev/null -w '%{http_code}' "$base_file?token=$token_b"); [[ "$foreign_code" == 404 ]] || { echo "unexpected foreign file response: $foreign_code" >&2; exit 1; }
stage=pocketbase-backup
backup_name="prod_s3_certification.zip"
code=$(request POST /api/backups "$admin_token" "$(jq -nc --arg name "$backup_name" '{name:$name}')"); [[ "$code" == 204 ]] || { echo "PocketBase backup create failed: HTTP $code" >&2; cat "$response" >&2; exit 1; }
for _ in $(seq 1 100); do [[ -s "$data/backups/$backup_name" ]] && break; sleep .25; done
[[ -s "$data/backups/$backup_name" ]]
jq -nc --arg record_id "$record_id" --arg owner_a_id "$owner_a_id" --arg owner_b_id "$owner_b_id" --arg filename "$filename" --arg sha256 "$sha" --argjson size "$size" --arg backup "$backup_name" '{record_id:$record_id,owner_a_id:$owner_a_id,owner_b_id:$owner_b_id,filename:$filename,sha256:$sha256,size:$size,pocketbase_backup:$backup,protected_owner_download:true,protected_foreign_denied:true,thumbnail_verified:true,pocketbase_backup_created:true}'
cleanup; trap - EXIT
REMOTE
)"

echo "[certification] verifying live Garage object bytes" >&2
record_id="$(jq -er .record_id <<<"$remote_json")"
filename="$(jq -er .filename <<<"$remote_json")"
expected_sha="$(jq -er .sha256 <<<"$remote_json")"
expected_size="$(jq -er .size <<<"$remote_json")"
objects="$(aws --endpoint-url "$GARAGE_S3_ENDPOINT" s3api list-objects-v2 --bucket "$GARAGE_BUCKET" --output json)"
object_key="$(jq -er --arg filename "$filename" '.Contents[] | select(.Key | endswith("/"+$filename)) | .Key' <<<"$objects")"
tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT
aws --endpoint-url "$GARAGE_S3_ENDPOINT" s3api get-object --bucket "$GARAGE_BUCKET" --key "$object_key" "$tmp_dir/live-object" >/dev/null
[[ "$(stat -f %z "$tmp_dir/live-object")" == "$expected_size" ]]
[[ "$(shasum -a 256 "$tmp_dir/live-object" | awk '{print $1}')" == "$expected_sha" ]]

echo "[certification] creating and restoring a fresh Garage Restic snapshot" >&2
previous_snapshot="$(ssh -o BatchMode=yes "$GARAGE_HOST" "RESTIC_PASSWORD_FILE=/root/.config/restic/password RESTIC_CACHE_DIR=/root/.cache/restic restic snapshots --repo rclone:gdrive_capsule:garage --host lotus --tag garage --json | jq -r 'sort_by(.time) | last | .id // \"\"'")"
if ! backup_result="$("$ROOT/hosts/daisy/scripts/app-restic-run.sh" garage "$GARAGE_CT_HOST" "$GARAGE_BACKUP_MAX_WAIT")"; then
  echo "Garage Restic backup failed; inspect with: just daisy-app-restic-status garage lotus" >&2
  exit 1
fi
backup_state="$(jq -er .state <<<"$backup_result")"
if [[ "$backup_state" == timed_out_but_running ]]; then
  echo "Garage Restic backup exceeded ${GARAGE_BACKUP_MAX_WAIT}s and continues independently; no duplicate was started." >&2
  echo "Follow it with: just daisy-app-restic-status garage lotus" >&2
  exit 1
fi
[[ "$backup_state" == completed ]] || { echo "unexpected Garage backup state: $backup_state" >&2; exit 1; }
current_snapshot="$(jq -er .snapshot_id <<<"$backup_result")"
[[ -n "$current_snapshot" && "$current_snapshot" != "$previous_snapshot" ]] || { echo 'Garage backup did not produce a fresh snapshot' >&2; exit 1; }

restore_json="$(ssh -o BatchMode=yes "$GARAGE_HOST" \
  "CURRENT_SNAPSHOT=$(printf '%q' "$current_snapshot") EXPECTED_SHA=$(printf '%q' "$expected_sha") EXPECTED_SIZE=$(printf '%q' "$expected_size") bash -s" <<'REMOTE'
set -euo pipefail
restore="/tmp/mimifit-garage-cert-$CURRENT_SNAPSHOT"
rm -rf "$restore"; mkdir -p "$restore"
RESTIC_PASSWORD_FILE=/root/.config/restic/password RESTIC_CACHE_DIR=/root/.cache/restic \
  restic restore "$CURRENT_SNAPSHOT" --repo rclone:gdrive_capsule:garage --target "$restore" >/dev/null
match=""
while IFS= read -r candidate; do
  [[ "$(sha256sum "$candidate" | awk '{print $1}')" == "$EXPECTED_SHA" ]] && { match="$candidate"; break; }
done < <(find "$restore" -type f -size "${EXPECTED_SIZE}c")
[[ -n "$match" ]]
jq -nc --arg snapshot "$CURRENT_SNAPSHOT" --arg restored_file "$match" '{garage_snapshot:$snapshot,garage_restored_file:$restored_file,garage_restored_bytes_verified:true}'
REMOTE
)"

jq -n --arg generated_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg bucket "$GARAGE_BUCKET" --arg object_key "$object_key" --argjson remote "$remote_json" --argjson restore "$restore_json" '$remote + $restore + {generated_at:$generated_at,status:"passed",bucket:$bucket,object_key:$object_key,garage_live_bytes_verified:true,cleanup_complete:false,bucket_empty:false}' >"$EVIDENCE"
chmod 600 "$EVIDENCE"
rm -rf "$tmp_dir"; trap - EXIT
jq '{status,bucket,protected_owner_download,protected_foreign_denied,thumbnail_verified,garage_live_bytes_verified,garage_restored_bytes_verified,pocketbase_backup_created}' "$EVIDENCE"
