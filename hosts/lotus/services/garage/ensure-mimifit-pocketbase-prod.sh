#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
OUTPUT_ENV_FILE="${3:-${XDG_STATE_HOME:-$HOME/.local/state}/mimifit-pocketbase/prod-live/s3.env}"
REQUIRED_CONFIRMATION="MIMIFIT-POCKETBASE-PROD"
GARAGE_HOST="${GARAGE_HOST:-root@lotus}"
GARAGE_CONTAINER="${GARAGE_CONTAINER:-garage}"
BUCKET="mimifit-pocketbase-files-prod"
KEY_NAME="mimifit-pocketbase-files-prod-app"
ENDPOINT="${MIMIFIT_POCKETBASE_PROD_ENDPOINT:-https://host.tailnet.example}"

case "$MODE" in
  dry-run|apply|check|credentials) ;;
  *)
    echo "Usage: $0 [dry-run|apply|check|credentials] [${REQUIRED_CONFIRMATION}] [output-env-file]" >&2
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

print_plan() {
  cat <<EOF_PLAN
MimiFit PocketBase production storage plan
  Garage host:       ${GARAGE_HOST}
  Garage container:  ${GARAGE_CONTAINER}
  Bucket:            ${BUCKET}
  Key:               ${KEY_NAME}
  Endpoint:          ${ENDPOINT}
  Permissions:       read + write on ${BUCKET} only
  Credential output: ${OUTPUT_ENV_FILE} (0600, local runtime state)

Dry-run performs no SSH connection and no mutation.
Apply creates only the named production bucket/key when missing and grants the
key access only to that bucket. It never revokes or broadens an existing grant.
Apply and credential rendering require the exact confirmation token:
  ${REQUIRED_CONFIRMATION}
EOF_PLAN
}

bucket_names() {
  remote_garage "bucket list" | awk 'NF > 0 {print $NF}' | sed '/^Name$/d'
}

check_exclusive_grants() {
  local candidate info unauthorized=0
  while IFS= read -r candidate; do
    [[ -n "$candidate" || "$candidate" == "$BUCKET" ]] || continue
    info="$(remote_garage "bucket info '$candidate'" 2>/dev/null || true)"
    if [[ "$candidate" != "$BUCKET" ]] && grep -Fq "$KEY_NAME" <<<"$info"; then
      echo "Key ${KEY_NAME} has an unauthorized grant on bucket ${candidate}." >&2
      unauthorized=1
    fi
  done < <(bucket_names)
  [[ "$unauthorized" == 0 ]]
}

check_resources() {
  wait_for_garage
  remote_garage "bucket info '$BUCKET'" >/dev/null 2>&1 || {
    echo "Garage production bucket is missing: ${BUCKET}." >&2
    return 1
  }
  remote_garage "key info '$KEY_NAME'" >/dev/null 2>&1 || {
    echo "Garage production key is missing: ${KEY_NAME}." >&2
    return 1
  }

  local bucket_info
  bucket_info="$(remote_garage "bucket info '$BUCKET'")"
  grep -Fq "$KEY_NAME" <<<"$bucket_info" || {
    echo "Key ${KEY_NAME} is not granted on bucket ${BUCKET}." >&2
    return 1
  }
  check_exclusive_grants
  echo "Garage production bucket and exclusive scoped key are present."
}

require_confirmation() {
  [[ "$CONFIRMATION" == "$REQUIRED_CONFIRMATION" ]] || {
    echo "$MODE requires exact confirmation: $0 $MODE $REQUIRED_CONFIRMATION" >&2
    exit 2
  }
}

write_credentials() {
  check_resources >/dev/null

  local tmp_dir raw_file clean_file env_tmp access_key secret_key
  tmp_dir="$(mktemp -d)"
  trap 'rm -rf "$tmp_dir"' RETURN
  chmod 700 "$tmp_dir"
  raw_file="$tmp_dir/key-info.raw"
  clean_file="$tmp_dir/key-info.clean"
  env_tmp="$tmp_dir/s3.env"
  : >"$raw_file"
  chmod 600 "$raw_file"

  remote_garage "key info --show-secret '$KEY_NAME'" >"$raw_file"
  sed $'s/\033\\[[0-9;]*[mK]//g' "$raw_file" >"$clean_file"
  access_key="$(awk -F: 'tolower($1) == "key id" {sub(/^[[:space:]]*/, "", $2); print $2; exit}' "$clean_file")"
  secret_key="$(awk -F: 'tolower($1) == "secret key" {sub(/^[[:space:]]*/, "", $2); print $2; exit}' "$clean_file")"

  if [[ ! "$access_key" =~ ^GK[[:alnum:]]{24}$ ]] || [[ ! "$secret_key" =~ ^[[:alnum:]]{64}$ ]]; then
    echo "Unable to parse Garage credentials for ${KEY_NAME}." >&2
    return 1
  fi

  cat >"$env_tmp" <<EOF_ENV
GARAGE_S3_ENDPOINT='${ENDPOINT}'
GARAGE_BUCKET='${BUCKET}'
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
  echo "Garage production credentials written to ${OUTPUT_ENV_FILE} (0600)."
}

case "$MODE" in
  dry-run)
    print_plan
    ;;
  apply)
    print_plan
    require_confirmation
    wait_for_garage
    if remote_garage "key info '$KEY_NAME'" >/dev/null 2>&1; then
      check_exclusive_grants
    fi
    ssh -o BatchMode=yes "$GARAGE_HOST" bash -s -- "$GARAGE_CONTAINER" "$BUCKET" "$KEY_NAME" <<'REMOTE'
set -euo pipefail
container="$1"
bucket="$2"
key_name="$3"
garage=(podman exec -e RUST_LOG=error "$container" /garage)

if ! "${garage[@]}" bucket info "$bucket" >/dev/null 2>&1; then
  "${garage[@]}" bucket create "$bucket" >/dev/null
fi
if ! "${garage[@]}" key info "$key_name" >/dev/null 2>&1; then
  "${garage[@]}" key create "$key_name" >/dev/null
fi
"${garage[@]}" bucket allow --read --write "$bucket" --key "$key_name" >/dev/null
REMOTE
    write_credentials
    check_resources
    ;;
  check)
    check_resources
    ;;
  credentials)
    require_confirmation
    write_credentials
    ;;
esac
