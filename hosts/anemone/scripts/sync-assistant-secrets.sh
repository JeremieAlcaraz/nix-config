#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
REQUIRED_CONFIRMATION="MIMIFIT-ASSISTANT-PROD"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SERVICE_DIR="$ROOT/hosts/anemone/services/mimifit"
# shellcheck disable=SC1091
source "$SERVICE_DIR/assistant-release.conf"
SECRETS_FILE="${ANEMONE_MIMIFIT_SECRETS_FILE:-$SERVICE_DIR/secrets/mimifit.yaml}"
SOURCE_ENV="${MIMIFIT_ASSISTANT_SOURCE_ENV:-$HOME/c/mimifit/assistant/.env}"
HOST="${MIMIFIT_HOST:-anemone}"
RUNTIME_FILE="/etc/mimifit-assistant/assistant.env"
if [[ -z "${SOPS_AGE_KEY_FILE:-}" && -f "$HOME/.config/sops/age/key.txt" ]]; then
  export SOPS_AGE_KEY_FILE="$HOME/.config/sops/age/key.txt"
fi

case "$MODE" in
  dry-run|prepare|apply|check) ;;
  *) echo "Usage: $0 [dry-run|prepare|apply|check] [$REQUIRED_CONFIRMATION]" >&2; exit 2 ;;
esac

print_plan() {
  cat <<EOF_PLAN
Anemone MimiFit assistant secret plan
  private source:      $SOURCE_ENV (must be mode 0600)
  encrypted manifest:  $SECRETS_FILE
  target host:         $HOST
  runtime destination: $RUNTIME_FILE (root:root 0600)
  provider mode:       openai
  model:               $MIMIFIT_ASSISTANT_MODEL
  bind port:           $MIMIFIT_ASSISTANT_PORT
  PocketBase:          $MIMIFIT_ASSISTANT_POCKETBASE_URL
  allowed origins:     $MIMIFIT_ASSISTANT_ALLOWED_ORIGINS

prepare copies only the validated OpenAI API key into the SOPS-encrypted MimiFit
manifest. apply decrypts it into an ephemeral directory and transfers one atomic
root-only environment file. Neither mode prints the key, restarts a service,
changes PocketBase, or publishes Tailscale. prepare/apply require the exact
confirmation token $REQUIRED_CONFIRMATION.
EOF_PLAN
}

require_confirmation() {
  [[ "$CONFIRMATION" == "$REQUIRED_CONFIRMATION" ]] || {
    echo "$MODE requires exact confirmation: $0 $MODE $REQUIRED_CONFIRMATION" >&2
    exit 2
  }
}

need() { command -v "$1" >/dev/null 2>&1 || { echo "missing required command: $1" >&2; exit 127; }; }

load_source_key() {
  [[ -f "$SOURCE_ENV" && "$(stat -f '%Lp' "$SOURCE_ENV")" == 600 ]] || {
    echo "assistant provider source is missing or not mode 0600: $SOURCE_ENV" >&2
    exit 1
  }
  set +u
  # shellcheck disable=SC1090
  source "$SOURCE_ENV"
  set -u
  [[ "${OPENAI_API_KEY:-}" =~ ^sk-[A-Za-z0-9_-]+$ && ${#OPENAI_API_KEY} -ge 23 && ${#OPENAI_API_KEY} -le 515 ]] || {
    echo "assistant provider source does not contain a valid bounded OpenAI API key" >&2
    exit 1
  }
}

prepare_manifest() {
  need jq
  need sops
  need yq
  load_source_key
  local tmp_dir secret_json
  tmp_dir="$(mktemp -d)"
  trap 'rm -rf "$tmp_dir"' RETURN
  chmod 700 "$tmp_dir"
  secret_json="$tmp_dir/assistant.json"
  jq -n --arg openai_api_key "$OPENAI_API_KEY" '{openai_api_key:$openai_api_key}' >"$secret_json"
  chmod 600 "$secret_json"
  sops set --value-file "$SECRETS_FILE" '["assistant"]' "$secret_json" >/dev/null
  sops -d "$SECRETS_FILE" >"$tmp_dir/verified.yaml"
  chmod 600 "$tmp_dir/verified.yaml"
  yq -e '(.assistant.openai_api_key | test("^sk-[A-Za-z0-9_-]+$")) and ((.assistant.openai_api_key | length) >= 23) and ((.assistant.openai_api_key | length) <= 515)' "$tmp_dir/verified.yaml" >/dev/null
  unset OPENAI_API_KEY
  rm -rf "$tmp_dir"
  trap - RETURN
  echo "Assistant provider key updated in the encrypted MimiFit manifest."
}

render_runtime_file() {
  need sops
  need yq
  local tmp_dir decrypted openai_api_key
  tmp_dir="$(mktemp -d)"
  trap 'rm -rf "$tmp_dir"' RETURN
  chmod 700 "$tmp_dir"
  decrypted="$tmp_dir/mimifit.yaml"
  sops -d "$SECRETS_FILE" >"$decrypted"
  chmod 600 "$decrypted"
  openai_api_key="$(yq -er '.assistant.openai_api_key' "$decrypted")"
  [[ "$openai_api_key" =~ ^sk-[A-Za-z0-9_-]+$ && ${#openai_api_key} -ge 23 && ${#openai_api_key} -le 515 ]]

  cat >"$tmp_dir/assistant.env" <<EOF_ENV
MIMIFIT_ASSISTANT_MODE='openai'
MIMIFIT_ASSISTANT_FAKE_SCENARIO='text'
MIMIFIT_ASSISTANT_PORT='$MIMIFIT_ASSISTANT_PORT'
MIMIFIT_ASSISTANT_ALLOWED_ORIGINS='$MIMIFIT_ASSISTANT_ALLOWED_ORIGINS'
MIMIFIT_POCKETBASE_URL='$MIMIFIT_ASSISTANT_POCKETBASE_URL'
OPENAI_API_KEY='$openai_api_key'
OPENAI_MODEL='$MIMIFIT_ASSISTANT_MODEL'
EOF_ENV
  chmod 600 "$tmp_dir/assistant.env"

  tailscale ssh "root@$HOST" 'set -euo pipefail; install -d -o root -g root -m 0700 /etc/mimifit-assistant'
  # shellcheck disable=SC2016
  tailscale ssh "root@$HOST" 'set -euo pipefail; tmp=$(mktemp /etc/mimifit-assistant/.assistant.XXXXXX); trap '\''rm -f "$tmp"'\'' EXIT; cat >"$tmp"; chmod 0600 "$tmp"; chown root:root "$tmp"; mv -f "$tmp" /etc/mimifit-assistant/assistant.env; trap - EXIT' <"$tmp_dir/assistant.env"
  unset openai_api_key OPENAI_API_KEY
  rm -rf "$tmp_dir"
  trap - RETURN
  echo "Assistant runtime environment transferred to Anemone without restarting services."
}

# shellcheck disable=SC2016
remote_check='set -euo pipefail
file=/etc/mimifit-assistant/assistant.env
test -f "$file"
test "$(stat -c %U:%G:%a "$file")" = root:root:600
source "$file"
[[ "$MIMIFIT_ASSISTANT_MODE" == openai ]]
[[ "$MIMIFIT_ASSISTANT_PORT" == 8091 ]]
[[ "$MIMIFIT_POCKETBASE_URL" == http://127.0.0.1:8090 ]]
[[ "$OPENAI_MODEL" == gpt-4.1-mini ]]
[[ "$OPENAI_API_KEY" =~ ^sk-[A-Za-z0-9_-]+$ && ${#OPENAI_API_KEY} -ge 23 && ${#OPENAI_API_KEY} -le 515 ]]
unset OPENAI_API_KEY'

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
    render_runtime_file
    tailscale ssh "root@$HOST" "$remote_check"
    ;;
  check)
    tailscale ssh "root@$HOST" "$remote_check"
    echo "Anemone assistant runtime environment is present and mode 0600."
    ;;
esac
