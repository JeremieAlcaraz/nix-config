#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
OUTPUT_ENV_FILE="${3:-${XDG_STATE_HOME:-$HOME/.local/state}/social-media-factory/garage/s3.env}"
APPLY_CONFIRMATION="SMF-GARAGE-APPLY"
CREDENTIALS_CONFIRMATION="SMF-GARAGE-CREDENTIALS"
CERTIFY_CONFIRMATION="SMF-GARAGE-CERTIFY"
GARAGE_HOST="${GARAGE_HOST:-root@lotus}"
GARAGE_CONTAINER="${GARAGE_CONTAINER:-garage}"
BUCKET="social-media-factory-assets"
BRAND_BUCKET="brand"
THIRD_BUCKET="inspiration"
KEY_NAME="social-media-factory-app"
ENDPOINT="${SMF_GARAGE_ENDPOINT:-https://host.tailnet.example}"
WORKER_ENV="/opt/daisy-apps/garage/thumbnail-worker.env"
BRAND_PROBE_KEY="demo-assets/assets/cat-banner.png"

case "$MODE" in
  dry-run|apply|check|credentials|certify) ;;
  *)
    echo "Usage: $0 [dry-run|apply|check|credentials|certify] [confirmation] [output-env-file]" >&2
    exit 2
    ;;
esac

remote_garage() {
  ssh -o BatchMode=yes "$GARAGE_HOST" \
    "podman exec -e RUST_LOG=error '$GARAGE_CONTAINER' /garage $*"
}

wait_for_garage() {
  local _attempt
  for _attempt in $(seq 1 20); do
    if ssh -o BatchMode=yes "$GARAGE_HOST" \
      "podman exec -e RUST_LOG=error '$GARAGE_CONTAINER' /garage status >/dev/null 2>&1"; then
      return 0
    fi
    sleep 1
  done
  echo "Garage did not become ready on ${GARAGE_HOST}." >&2
  return 1
}

strip_ansi() {
  sed $'s/\033\\[[0-9;]*[mK]//g'
}

print_plan() {
  cat <<EOF_PLAN
Social Media Factory Garage storage plan
  Garage host:       ${GARAGE_HOST}
  Garage container:  ${GARAGE_CONTAINER}
  Upload bucket:     ${BUCKET}
  External bucket:   ${BRAND_BUCKET} (read-only)
  Application key:   ${KEY_NAME}
  Endpoint:          ${ENDPOINT}
  Credential output: ${OUTPUT_ENV_FILE} (0600, local runtime state)
  Thumbnail worker:  ${BUCKET} -> _thumbs/<source-key>.webp
  Backup boundary:   /opt/daisy-apps/garage/data (global Garage Restic source)

Application permissions:
  - read + write on ${BUCKET}
  - read-only on ${BRAND_BUCKET}
  - no owner/create-bucket permission
  - fail closed on every other bucket grant

Dry-run performs no SSH connection and no mutation.
Apply creates or converges only the declared bucket, key, ACLs and thumbnail
worker membership. It also renders the application credentials locally without
printing them. Apply requires this exact confirmation token:
  ${APPLY_CONFIRMATION}

Credential refresh and synthetic certification use separate confirmations:
  ${CREDENTIALS_CONFIRMATION}
  ${CERTIFY_CONFIRMATION}
EOF_PLAN
}

permission_for() {
  local bucket="$1" key_id="$2"
  remote_garage "bucket info '$bucket'" | strip_ansi | awk -v key_id="$key_id" '$2 == key_id {print $1; exit}'
}

app_grants() {
  remote_garage "key info '$KEY_NAME'" | strip_ansi | awk '
    /^==== BUCKETS FOR THIS KEY ====/ {in_buckets=1; next}
    in_buckets && $1 ~ /^[RWO]+$/ {print $1 "\t" $2 "\t" $3}
  '
}

check_no_unauthorized_app_grants() {
  local grants permissions bucket_id aliases
  grants="$(app_grants)"
  while IFS=$'\t' read -r permissions bucket_id aliases; do
    [[ -n "$permissions" ]] || continue
    aliases="${aliases%,}"
    case "$aliases" in
      "$BUCKET"|"$BRAND_BUCKET") ;;
      *)
        echo "Key ${KEY_NAME} has an unauthorized grant on bucket ${aliases:-$bucket_id}." >&2
        return 1
        ;;
    esac
  done <<<"$grants"
}

check_app_grant_set() {
  local key_info grants row_count=0 permissions bucket_id aliases
  key_info="$(remote_garage "key info '$KEY_NAME'" | strip_ansi)"
  grants="$(awk '
    /^==== BUCKETS FOR THIS KEY ====/ {in_buckets=1; next}
    in_buckets && $1 ~ /^[RWO]+$/ {print $1 "\t" $2 "\t" $3}
  ' <<<"$key_info")"
  while IFS=$'\t' read -r permissions bucket_id aliases; do
    [[ -n "$permissions" ]] || continue
    aliases="${aliases%,}"
    row_count=$((row_count + 1))
    case "$aliases" in
      "$BUCKET") [[ "$permissions" == "RW" ]] || {
        echo "Key ${KEY_NAME} must have RW (not ${permissions}) on ${BUCKET}." >&2
        return 1
      } ;;
      "$BRAND_BUCKET") [[ "$permissions" == "R" ]] || {
        echo "Key ${KEY_NAME} must have R only (not ${permissions}) on ${BRAND_BUCKET}." >&2
        return 1
      } ;;
      *)
        echo "Key ${KEY_NAME} has an unauthorized grant on bucket ${aliases:-$bucket_id}." >&2
        return 1
        ;;
    esac
  done <<<"$grants"
  [[ "$row_count" == 2 ]] || {
    echo "Key ${KEY_NAME} must have exactly two bucket grants." >&2
    return 1
  }
  grep -Eq '^Can create buckets:[[:space:],]*false[[:space:],]*$' <<<"$key_info" || {
    echo "Key ${KEY_NAME} must not create buckets." >&2
    return 1
  }
}

worker_key_id() {
  ssh -o BatchMode=yes "$GARAGE_HOST" bash -s -- "$WORKER_ENV" <<'REMOTE'
set -euo pipefail
env_file="$1"
[[ -r "$env_file" ]]
# shellcheck disable=SC1090
source "$env_file"
printf '%s' "${S3_ACCESS_KEY_ID:-}"
REMOTE
}

check_worker() {
  local key_id permissions
  key_id="$(worker_key_id)"
  [[ "$key_id" =~ ^GK[[:alnum:]]{24}$ ]] || {
    echo "Unable to resolve the dedicated thumbnail worker key." >&2
    return 1
  }
  permissions="$(permission_for "$BUCKET" "$key_id")"
  [[ "$permissions" == "RW" ]] || {
    echo "Thumbnail worker key must have RW on ${BUCKET}." >&2
    return 1
  }
  ssh -o BatchMode=yes "$GARAGE_HOST" bash -s -- "$WORKER_ENV" "$BUCKET" <<'REMOTE'
set -euo pipefail
env_file="$1"
bucket="$2"
# shellcheck disable=SC1090
source "$env_file"
case ",${GARAGE_THUMBNAIL_BUCKETS:-}," in
  *",${bucket},"*) ;;
  *) exit 1 ;;
esac
systemctl is-active garage-thumbnail-worker.service >/dev/null
REMOTE
}

check_resources() {
  wait_for_garage
  remote_garage "bucket info '$BUCKET'" >/dev/null 2>&1 || {
    echo "Garage bucket is missing: ${BUCKET}." >&2
    return 1
  }
  remote_garage "bucket info '$BRAND_BUCKET'" >/dev/null 2>&1 || {
    echo "Garage external bucket is missing: ${BRAND_BUCKET}." >&2
    return 1
  }
  remote_garage "key info '$KEY_NAME'" >/dev/null 2>&1 || {
    echo "Garage key is missing: ${KEY_NAME}." >&2
    return 1
  }
  check_app_grant_set
  check_worker
  echo "Garage bucket, least-privilege application key and thumbnail worker are converged."
}

require_confirmation() {
  local expected="$1"
  [[ "$CONFIRMATION" == "$expected" ]] || {
    echo "$MODE requires exact confirmation: $0 $MODE $expected" >&2
    exit 2
  }
}

preflight_apply() {
  wait_for_garage
  remote_garage "bucket info '$BRAND_BUCKET'" >/dev/null 2>&1 || {
    echo "Garage external bucket is missing: ${BRAND_BUCKET}." >&2
    return 1
  }
  worker_key_id | grep -Eq '^GK[[:alnum:]]{24}$' || {
    echo "Thumbnail worker credentials are unavailable." >&2
    return 1
  }
  if remote_garage "key info '$KEY_NAME'" >/dev/null 2>&1; then
    check_no_unauthorized_app_grants
  fi
}

converge_resources() {
  ssh -o BatchMode=yes "$GARAGE_HOST" bash -s -- \
    "$GARAGE_CONTAINER" "$BUCKET" "$BRAND_BUCKET" "$KEY_NAME" "$WORKER_ENV" <<'REMOTE'
set -euo pipefail
container="$1"
bucket="$2"
brand_bucket="$3"
key_name="$4"
worker_env="$5"
garage=(podman exec -e RUST_LOG=error "$container" /garage)

[[ -r "$worker_env" ]]
# shellcheck disable=SC1090
source "$worker_env"
worker_key_id="${S3_ACCESS_KEY_ID:-}"
[[ "$worker_key_id" =~ ^GK[[:alnum:]]{24}$ ]]
"${garage[@]}" bucket info "$brand_bucket" >/dev/null 2>&1
"${garage[@]}" key info "$worker_key_id" >/dev/null 2>&1

if ! "${garage[@]}" bucket info "$bucket" >/dev/null 2>&1; then
  "${garage[@]}" bucket create "$bucket" >/dev/null
fi
if ! "${garage[@]}" key info "$key_name" >/dev/null 2>&1; then
  "${garage[@]}" key create "$key_name" >/dev/null
fi

# Allow and deny flags are intentionally both used: Garage leaves unspecified
# permission bits unchanged, so exact least privilege requires explicit denies.
"${garage[@]}" key deny --create-bucket "$key_name" >/dev/null
"${garage[@]}" bucket deny --owner "$bucket" --key "$key_name" >/dev/null
"${garage[@]}" bucket allow --read --write "$bucket" --key "$key_name" >/dev/null
"${garage[@]}" bucket deny --write --owner "$brand_bucket" --key "$key_name" >/dev/null
"${garage[@]}" bucket allow --read "$brand_bucket" --key "$key_name" >/dev/null
"${garage[@]}" bucket deny --owner "$bucket" --key "$worker_key_id" >/dev/null
"${garage[@]}" bucket allow --read --write "$bucket" --key "$worker_key_id" >/dev/null
REMOTE
}

activate_worker_bucket() {
  ssh -o BatchMode=yes "$GARAGE_HOST" bash -s -- "$WORKER_ENV" "$BUCKET" <<'REMOTE'
set -euo pipefail
env_file="$1"
bucket="$2"
[[ -f "$env_file" ]]
# shellcheck disable=SC1090
source "$env_file"
current="${GARAGE_THUMBNAIL_BUCKETS:-}"
case ",$current," in
  *",$bucket,"*) next="$current" ;;
  *) next="${current:+$current,}$bucket" ;;
esac
tmp="$(mktemp "${env_file}.XXXXXX")"
trap 'rm -f "$tmp"' EXIT
awk -v replacement="GARAGE_THUMBNAIL_BUCKETS=$next" '
  BEGIN {replaced=0}
  /^GARAGE_THUMBNAIL_BUCKETS=/ {print replacement; replaced=1; next}
  {print}
  END {if (!replaced) print replacement}
' "$env_file" >"$tmp"
chmod 600 "$tmp"
chown --reference="$env_file" "$tmp"
mv -f "$tmp" "$env_file"
trap - EXIT
systemctl restart garage-thumbnail-worker.service
systemctl is-active garage-thumbnail-worker.service >/dev/null
REMOTE
}

write_credentials() {
  check_resources >/dev/null

  local tmp_dir raw_file clean_file env_tmp access_key secret_key
  tmp_dir="$(mktemp -d)"
  chmod 700 "$tmp_dir"
  raw_file="$tmp_dir/key-info.raw"
  clean_file="$tmp_dir/key-info.clean"
  env_tmp="$tmp_dir/s3.env"
  cleanup_credentials() { rm -rf "$tmp_dir"; }
  trap cleanup_credentials RETURN
  : >"$raw_file"
  chmod 600 "$raw_file"

  remote_garage "key info --show-secret '$KEY_NAME'" >"$raw_file"
  strip_ansi <"$raw_file" >"$clean_file"
  access_key="$(awk -F: 'tolower($1) == "key id" {sub(/^[[:space:]]*/, "", $2); print $2; exit}' "$clean_file")"
  secret_key="$(awk -F: 'tolower($1) == "secret key" {sub(/^[[:space:]]*/, "", $2); print $2; exit}' "$clean_file")"

  if [[ ! "$access_key" =~ ^GK[[:alnum:]]{24}$ ]] || [[ ! "$secret_key" =~ ^[[:alnum:]]{64}$ ]]; then
    echo "Unable to parse Garage credentials for ${KEY_NAME}." >&2
    return 1
  fi

  cat >"$env_tmp" <<EOF_ENV
GARAGE_S3_ENDPOINT='${ENDPOINT}'
GARAGE_UPLOAD_BUCKET='${BUCKET}'
GARAGE_BRAND_BUCKET='${BRAND_BUCKET}'
GARAGE_ACCESS_KEY_ID='${access_key}'
GARAGE_SECRET_ACCESS_KEY='${secret_key}'
AWS_ACCESS_KEY_ID='${access_key}'
AWS_SECRET_ACCESS_KEY='${secret_key}'
AWS_DEFAULT_REGION='garage'
EOF_ENV
  chmod 600 "$env_tmp"
  mkdir -p "$(dirname "$OUTPUT_ENV_FILE")"
  install -m 600 "$env_tmp" "$OUTPUT_ENV_FILE"
  unset access_key secret_key
  rm -rf "$tmp_dir"
  trap - RETURN
  echo "Garage credentials written to ${OUTPUT_ENV_FILE} (0600)."
}

certify_s3_contract() {
  require_confirmation "$CERTIFY_CONFIRMATION"
  check_resources >/dev/null
  [[ -r "$OUTPUT_ENV_FILE" ]] || {
    echo "Credential file is missing: ${OUTPUT_ENV_FILE}." >&2
    return 1
  }
  [[ "$(stat -f '%Lp' "$OUTPUT_ENV_FILE" 2>/dev/null || stat -c '%a' "$OUTPUT_ENV_FILE")" == 600 ]] || {
    echo "Credential file must have mode 0600." >&2
    return 1
  }
  command -v aws >/dev/null || {
    echo "AWS CLI is required for certification." >&2
    return 1
  }

  set -a
  # shellcheck disable=SC1090
  source "$OUTPUT_ENV_FILE"
  set +a
  local tmp_dir object_key thumbnail_key uploaded=0
  tmp_dir="$(mktemp -d)"
  chmod 700 "$tmp_dir"
  object_key="_certification/social-media-factory-$(date -u +%Y%m%dT%H%M%SZ)-$$.png"
  thumbnail_key="_thumbs/${object_key}.webp"
  cleanup_certification() {
    if [[ "$uploaded" == 1 ]]; then
      AWS_PAGER='' aws --endpoint-url "$GARAGE_S3_ENDPOINT" --region garage s3api delete-object \
        --bucket "$GARAGE_UPLOAD_BUCKET" --key "$thumbnail_key" >/dev/null 2>&1 || true
      AWS_PAGER='' aws --endpoint-url "$GARAGE_S3_ENDPOINT" --region garage s3api delete-object \
        --bucket "$GARAGE_UPLOAD_BUCKET" --key "$object_key" >/dev/null 2>&1 || true
    fi
    rm -rf "$tmp_dir"
  }
  trap cleanup_certification RETURN

  python3 - "$tmp_dir/probe.png" <<'PY'
import base64, pathlib, sys
pathlib.Path(sys.argv[1]).write_bytes(base64.b64decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
))
PY
  local expected_sha actual_sha
  expected_sha="$(shasum -a 256 "$tmp_dir/probe.png" | awk '{print $1}')"

  AWS_PAGER='' aws --endpoint-url "$GARAGE_S3_ENDPOINT" --region garage s3api put-object \
    --bucket "$GARAGE_UPLOAD_BUCKET" --key "$object_key" --body "$tmp_dir/probe.png" >/dev/null
  uploaded=1
  AWS_PAGER='' aws --endpoint-url "$GARAGE_S3_ENDPOINT" --region garage s3api get-object \
    --bucket "$GARAGE_UPLOAD_BUCKET" --key "$object_key" "$tmp_dir/readback.png" >/dev/null
  actual_sha="$(shasum -a 256 "$tmp_dir/readback.png" | awk '{print $1}')"
  [[ "$actual_sha" == "$expected_sha" ]] || {
    echo "Synthetic upload checksum mismatch." >&2
    return 1
  }

  AWS_PAGER='' aws --endpoint-url "$GARAGE_S3_ENDPOINT" --region garage s3api list-objects-v2 \
    --bucket "$GARAGE_UPLOAD_BUCKET" --max-keys 1 >/dev/null
  AWS_PAGER='' aws --endpoint-url "$GARAGE_S3_ENDPOINT" --region garage s3api get-object \
    --bucket "$GARAGE_BRAND_BUCKET" --key "$BRAND_PROBE_KEY" "$tmp_dir/brand-probe" >/dev/null

  if AWS_PAGER='' aws --endpoint-url "$GARAGE_S3_ENDPOINT" --region garage s3api put-object \
    --bucket "$GARAGE_BRAND_BUCKET" --key "$object_key" --body "$tmp_dir/probe.png" >/dev/null 2>&1; then
    echo "CRITICAL: Brand unexpectedly accepted a write; stop and inspect immediately." >&2
    return 1
  fi
  if AWS_PAGER='' aws --endpoint-url "$GARAGE_S3_ENDPOINT" --region garage s3api list-objects-v2 \
    --bucket "$THIRD_BUCKET" --max-keys 1 >/dev/null 2>&1; then
    echo "Application key unexpectedly accessed undeclared bucket ${THIRD_BUCKET}." >&2
    return 1
  fi

  local _attempt
  for _attempt in $(seq 1 72); do
    if AWS_PAGER='' aws --endpoint-url "$GARAGE_S3_ENDPOINT" --region garage s3api head-object \
      --bucket "$GARAGE_UPLOAD_BUCKET" --key "$thumbnail_key" >/dev/null 2>&1; then
      break
    fi
    sleep 5
  done
  AWS_PAGER='' aws --endpoint-url "$GARAGE_S3_ENDPOINT" --region garage s3api head-object \
    --bucket "$GARAGE_UPLOAD_BUCKET" --key "$thumbnail_key" >/dev/null 2>&1 || {
      echo "Thumbnail did not appear within the six-minute certification window." >&2
      return 1
    }

  AWS_PAGER='' aws --endpoint-url "$GARAGE_S3_ENDPOINT" --region garage s3api delete-object \
    --bucket "$GARAGE_UPLOAD_BUCKET" --key "$thumbnail_key" >/dev/null
  AWS_PAGER='' aws --endpoint-url "$GARAGE_S3_ENDPOINT" --region garage s3api delete-object \
    --bucket "$GARAGE_UPLOAD_BUCKET" --key "$object_key" >/dev/null
  uploaded=0
  rm -rf "$tmp_dir"
  trap - RETURN
  echo "Garage S3 certification passed: own RW, Brand R-only, third bucket denied, thumbnail verified and synthetic objects removed."
}

case "$MODE" in
  dry-run)
    print_plan
    ;;
  apply)
    print_plan
    require_confirmation "$APPLY_CONFIRMATION"
    preflight_apply
    converge_resources
    activate_worker_bucket
    check_resources
    write_credentials
    ;;
  check)
    check_resources
    ;;
  credentials)
    require_confirmation "$CREDENTIALS_CONFIRMATION"
    write_credentials
    ;;
  certify)
    certify_s3_contract
    ;;
esac
