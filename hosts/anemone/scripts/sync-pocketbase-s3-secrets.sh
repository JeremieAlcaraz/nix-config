#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
REQUIRED_CONFIRMATION="MIMIFIT-POCKETBASE-PROD"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SECRETS_FILE="${ANEMONE_MIMIFIT_SECRETS_FILE:-$ROOT/hosts/anemone/services/mimifit/secrets/mimifit.yaml}"
GARAGE_ENV="${MIMIFIT_POCKETBASE_PROD_S3_ENV:-${XDG_STATE_HOME:-$HOME/.local/state}/mimifit-pocketbase/prod-live/s3.env}"
HOST="${MIMIFIT_HOST:-anemone}"
EXPECTED_BUCKET="mimifit-pocketbase-files-prod"
EXPECTED_ENDPOINT="https://host.tailnet.example"

case "$MODE" in
  dry-run|prepare|apply|check) ;;
  *) echo "Usage: $0 [dry-run|prepare|apply|check] [${REQUIRED_CONFIRMATION}]" >&2; exit 2 ;;
esac

print_plan() {
  cat <<EOF_PLAN
Anemone PocketBase S3 secret plan
  Garage source:       ${GARAGE_ENV} (must be 0600)
  encrypted manifest:  ${SECRETS_FILE}
  target host:         ${HOST}
  encryption runtime:  /etc/mimifit/pocketbase-encryption.env (0600)
  S3 config runtime:   /root/.config/mimifit/pocketbase-s3.env (0600)
  expected bucket:     ${EXPECTED_BUCKET}
  expected endpoint:   ${EXPECTED_ENDPOINT}

prepare updates only the SOPS-encrypted manifest from the local Garage credential
file. apply decrypts that manifest into ephemeral files, transfers the two 0600
runtime files atomically, and never restarts PocketBase or changes its settings.
prepare/apply require the exact confirmation token ${REQUIRED_CONFIRMATION}.
EOF_PLAN
}

require_confirmation() {
  [[ "$CONFIRMATION" == "$REQUIRED_CONFIRMATION" ]] || {
    echo "$MODE requires exact confirmation: $0 $MODE $REQUIRED_CONFIRMATION" >&2
    exit 2
  }
}

need() { command -v "$1" >/dev/null 2>&1 || { echo "missing required command: $1" >&2; exit 127; }; }

validate_garage_env() {
  [[ -f "$GARAGE_ENV" && "$(stat -f '%Lp' "$GARAGE_ENV")" == 600 ]] || {
    echo "Garage production credential file is missing or not mode 0600: $GARAGE_ENV" >&2
    exit 1
  }
  set +u
  # shellcheck disable=SC1090
  source "$GARAGE_ENV"
  set -u
  [[ "${GARAGE_BUCKET:-}" == "$EXPECTED_BUCKET" ]] || { echo "unexpected Garage bucket" >&2; exit 1; }
  [[ "${GARAGE_S3_ENDPOINT:-}" == "$EXPECTED_ENDPOINT" ]] || { echo "unexpected Garage endpoint" >&2; exit 1; }
  [[ "${GARAGE_ACCESS_KEY_ID:-}" =~ ^GK[[:alnum:]]{24}$ ]] || { echo "invalid Garage access key id" >&2; exit 1; }
  [[ "${GARAGE_SECRET_ACCESS_KEY:-}" =~ ^[[:alnum:]]{64}$ ]] || { echo "invalid Garage secret key" >&2; exit 1; }
}

prepare_manifest() {
  need sops
  need jq
  validate_garage_env
  local tmp_dir current_key secret_json
  tmp_dir="$(mktemp -d)"
  trap 'rm -rf "$tmp_dir"' RETURN
  chmod 700 "$tmp_dir"

  current_key="$(sops -d "$SECRETS_FILE" | yq -r '.pocketbase.encryption_key // ""')"
  if [[ -z "$current_key" ]]; then
    current_key="$(od -An -N24 -tx1 /dev/urandom | tr -d ' \n' | cut -c1-32)"
  fi
  [[ ${#current_key} == 32 ]] || { echo "PocketBase settings encryption key must be exactly 32 characters" >&2; return 1; }

  secret_json="$tmp_dir/pocketbase.json"
  jq -n \
    --arg encryption_key "$current_key" \
    --arg endpoint "$GARAGE_S3_ENDPOINT" \
    --arg bucket "$GARAGE_BUCKET" \
    --arg access_key_id "$GARAGE_ACCESS_KEY_ID" \
    --arg secret_access_key "$GARAGE_SECRET_ACCESS_KEY" \
    '{encryption_key:$encryption_key,s3_endpoint:$endpoint,s3_bucket:$bucket,s3_access_key_id:$access_key_id,s3_secret_access_key:$secret_access_key}' \
    >"$secret_json"
  chmod 600 "$secret_json"
  sops set --value-file "$SECRETS_FILE" '["pocketbase"]' "$secret_json" >/dev/null
  sops -d "$SECRETS_FILE" >"$tmp_dir/verified.yaml"
  chmod 600 "$tmp_dir/verified.yaml"
  yq -e '.pocketbase.encryption_key | length == 32' "$tmp_dir/verified.yaml" >/dev/null
  yq -e '.pocketbase.s3_bucket == "mimifit-pocketbase-files-prod"' "$tmp_dir/verified.yaml" >/dev/null
  unset current_key GARAGE_SECRET_ACCESS_KEY GARAGE_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_ACCESS_KEY_ID
  rm -rf "$tmp_dir"
  trap - RETURN
  echo "PocketBase S3 values updated in the encrypted MimiFit manifest."
}

render_runtime_files() {
  need sops
  need yq
  local tmp_dir decrypted encryption_key endpoint bucket access_key secret_key
  tmp_dir="$(mktemp -d)"
  trap 'rm -rf "$tmp_dir"' RETURN
  chmod 700 "$tmp_dir"
  decrypted="$tmp_dir/mimifit.yaml"
  sops -d "$SECRETS_FILE" >"$decrypted"
  chmod 600 "$decrypted"
  encryption_key="$(yq -er '.pocketbase.encryption_key' "$decrypted")"
  endpoint="$(yq -er '.pocketbase.s3_endpoint' "$decrypted")"
  bucket="$(yq -er '.pocketbase.s3_bucket' "$decrypted")"
  access_key="$(yq -er '.pocketbase.s3_access_key_id' "$decrypted")"
  secret_key="$(yq -er '.pocketbase.s3_secret_access_key' "$decrypted")"
  [[ ${#encryption_key} == 32 && "$endpoint" == "$EXPECTED_ENDPOINT" && "$bucket" == "$EXPECTED_BUCKET" ]]
  [[ "$access_key" =~ ^GK[[:alnum:]]{24}$ && "$secret_key" =~ ^[[:alnum:]]{64}$ ]]

  printf "MIMIFIT_POCKETBASE_ENCRYPTION_KEY='%s'\n" "$encryption_key" >"$tmp_dir/encryption.env"
  cat >"$tmp_dir/s3.env" <<EOF_ENV
MIMIFIT_POCKETBASE_S3_ENDPOINT='${endpoint}'
MIMIFIT_POCKETBASE_S3_BUCKET='${bucket}'
MIMIFIT_POCKETBASE_S3_ACCESS_KEY_ID='${access_key}'
MIMIFIT_POCKETBASE_S3_SECRET_ACCESS_KEY='${secret_key}'
EOF_ENV
  chmod 600 "$tmp_dir/encryption.env" "$tmp_dir/s3.env"

  tailscale ssh "root@$HOST" 'set -euo pipefail; install -d -m 0755 /etc/mimifit; install -d -m 0700 /root/.config/mimifit'
  # shellcheck disable=SC2016
  tailscale ssh "root@$HOST" 'set -euo pipefail; tmp=$(mktemp /etc/mimifit/.pocketbase-encryption.XXXXXX); trap '\''rm -f "$tmp"'\'' EXIT; cat >"$tmp"; chmod 0600 "$tmp"; chown root:root "$tmp"; mv -f "$tmp" /etc/mimifit/pocketbase-encryption.env; trap - EXIT' <"$tmp_dir/encryption.env"
  # shellcheck disable=SC2016
  tailscale ssh "root@$HOST" 'set -euo pipefail; tmp=$(mktemp /root/.config/mimifit/.pocketbase-s3.XXXXXX); trap '\''rm -f "$tmp"'\'' EXIT; cat >"$tmp"; chmod 0600 "$tmp"; chown root:root "$tmp"; mv -f "$tmp" /root/.config/mimifit/pocketbase-s3.env; trap - EXIT' <"$tmp_dir/s3.env"
  unset encryption_key access_key secret_key
  rm -rf "$tmp_dir"
  trap - RETURN
  echo "PocketBase encryption and S3 runtime files transferred to Anemone."
}

# shellcheck disable=SC2016
remote_check='set -euo pipefail
for file in /etc/mimifit/pocketbase-encryption.env /root/.config/mimifit/pocketbase-s3.env; do
  test -f "$file"
  test "$(stat -c %U:%G:%a "$file")" = root:root:600
done
source /etc/mimifit/pocketbase-encryption.env
source /root/.config/mimifit/pocketbase-s3.env
[[ ${#MIMIFIT_POCKETBASE_ENCRYPTION_KEY} == 32 ]]
[[ "$MIMIFIT_POCKETBASE_S3_ENDPOINT" == "https://host.tailnet.example" ]]
[[ "$MIMIFIT_POCKETBASE_S3_BUCKET" == "mimifit-pocketbase-files-prod" ]]
[[ "$MIMIFIT_POCKETBASE_S3_ACCESS_KEY_ID" =~ ^GK[[:alnum:]]{24}$ ]]
[[ "$MIMIFIT_POCKETBASE_S3_SECRET_ACCESS_KEY" =~ ^[[:alnum:]]{64}$ ]]
unset MIMIFIT_POCKETBASE_ENCRYPTION_KEY MIMIFIT_POCKETBASE_S3_ACCESS_KEY_ID MIMIFIT_POCKETBASE_S3_SECRET_ACCESS_KEY'

case "$MODE" in
  dry-run)
    print_plan
    ;;
  prepare)
    print_plan
    require_confirmation
    prepare_manifest
    ;;
  apply)
    print_plan
    require_confirmation
    render_runtime_files
    tailscale ssh "root@$HOST" "$remote_check"
    ;;
  check)
    tailscale ssh "root@$HOST" "$remote_check"
    echo "Anemone PocketBase S3 runtime secret files are present and mode 0600."
    ;;
esac
