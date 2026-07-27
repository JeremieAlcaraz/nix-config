#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
APP_NAME="${DEV_STORAGE_APP:-inspiration}"
OUTPUT_ENV_FILE="${2:-${XDG_STATE_HOME:-$HOME/.local/state}/${APP_NAME}/dev-live/s3.env}"
GARAGE_HOST="${GARAGE_HOST:-root@lotus}"
GARAGE_CONTAINER="${GARAGE_CONTAINER:-garage}"
BUCKET="${DEV_STORAGE_BUCKET:-${INSPIRATION_DEV_BUCKET:-${APP_NAME}-dev}}"
KEY_NAME="${DEV_STORAGE_KEY_NAME:-${INSPIRATION_DEV_KEY_NAME:-${APP_NAME}-dev-app}}"
ENDPOINT="${DEV_STORAGE_ENDPOINT:-${INSPIRATION_DEV_ENDPOINT:-https://host.tailnet.example}}"

case "$MODE" in
  dry-run|apply|check|credentials) ;;
  *)
    echo "Usage: $0 [dry-run|apply|check|credentials] [output-env-file]" >&2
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
  cat <<EOF
${APP_NAME} remote development storage plan
  Garage host: ${GARAGE_HOST}
  Garage container: ${GARAGE_CONTAINER}
  Bucket: ${BUCKET}
  Key: ${KEY_NAME}
  Endpoint: ${ENDPOINT}
  Permissions: read + write on ${BUCKET} only (no production bucket grant)
  Credential output: ${OUTPUT_ENV_FILE} (0600, local runtime state)

Dry-run performs no SSH connection and no mutation.
Apply creates only the named development bucket/key when missing, then grants that key access only to the development bucket.
EOF
}

check_resources() {
  wait_for_garage
  if ! remote_garage "bucket info '$BUCKET'" >/dev/null 2>&1; then
    echo "Garage development bucket is missing: ${BUCKET}." >&2
    return 1
  fi
  if ! remote_garage "key info '$KEY_NAME'" >/dev/null 2>&1; then
    echo "Garage development key is missing: ${KEY_NAME}." >&2
    return 1
  fi

  local bucket_info
  bucket_info="$(remote_garage "bucket info '$BUCKET'")"
  if ! grep -Fq "$KEY_NAME" <<<"$bucket_info"; then
    echo "Key ${KEY_NAME} is not granted on bucket ${BUCKET}." >&2
    return 1
  fi
  echo "Garage development bucket and key are present and linked."
}

write_credentials() {
  check_resources >/dev/null

  local raw_file clean_file env_tmp access_key secret_key
  raw_file="$(mktemp)"
  clean_file="$(mktemp)"
  env_tmp="$(mktemp)"
  trap 'rm -f "$raw_file" "$clean_file" "$env_tmp"' RETURN
  chmod 600 "$raw_file" "$clean_file" "$env_tmp"

  remote_garage "key info --show-secret '$KEY_NAME'" >"$raw_file"
  sed $'s/\033\\[[0-9;]*[mK]//g' "$raw_file" >"$clean_file"
  access_key="$(awk -F: 'tolower($1) == "key id" {sub(/^[[:space:]]*/, "", $2); print $2; exit}' "$clean_file")"
  secret_key="$(awk -F: 'tolower($1) == "secret key" {sub(/^[[:space:]]*/, "", $2); print $2; exit}' "$clean_file")"

  if [[ ! "$access_key" =~ ^GK[[:alnum:]]{24}$ ]] || [[ ! "$secret_key" =~ ^[[:alnum:]]{64}$ ]]; then
    echo "Unable to parse Garage credentials for ${KEY_NAME}." >&2
    return 1
  fi

  cat >"$env_tmp" <<EOF
GARAGE_S3_ENDPOINT='${ENDPOINT}'
GARAGE_BUCKET='${BUCKET}'
GARAGE_ACCESS_KEY_ID='${access_key}'
GARAGE_SECRET_ACCESS_KEY='${secret_key}'
AWS_ACCESS_KEY_ID='${access_key}'
AWS_SECRET_ACCESS_KEY='${secret_key}'
AWS_DEFAULT_REGION='garage'
EOF

  mkdir -p "$(dirname "$OUTPUT_ENV_FILE")"
  install -m 600 "$env_tmp" "$OUTPUT_ENV_FILE"
  rm -f "$raw_file" "$clean_file" "$env_tmp"
  trap - RETURN
  echo "Garage development credentials written to ${OUTPUT_ENV_FILE} (0600)."
}

case "$MODE" in
  dry-run)
    print_plan
    ;;
  apply)
    print_plan
    wait_for_garage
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
    write_credentials
    ;;
esac
