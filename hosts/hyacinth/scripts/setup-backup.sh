#!/usr/bin/env bash
set -euo pipefail

# 1Password : service account `agents` (Trousseau op-service-account / agents) si présent,
# sinon l'app. Le token n'est passé qu'au processus op (infra#954).
op() {
  local token
  if [[ -z "${OP_SERVICE_ACCOUNT_TOKEN:-}" ]] && token="$(/usr/bin/security find-generic-password -s op-service-account -a agents -w 2>/dev/null)"; then
    OP_SERVICE_ACCOUNT_TOKEN="$token" command op "$@"
  else
    command op "$@"
  fi
}

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
case "$MODE" in
  dry-run|check|apply) ;;
  *) echo "usage: $0 [dry-run|check|apply] [hyacinth]" >&2; exit 2 ;;
esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
BACKUP_DIR="$ROOT/hosts/hyacinth/services/hermes-gateway/backup"
RUNTIME_FILE="$ROOT/ops/proxmox/lxc-app-host/runtime-file.sh"
COMMON_SECRETS="${CROCUS_COMMON_SECRETS_FILE:-$ROOT/secrets/common.yaml}"
# Single source of truth for the repository password (infra#902); read in the authenticated 1Password tmux session.
RESTIC_PASSWORD_REF="op://agents/hermes-runtime-restic-password/password"
HOST="hyacinth"
RCLONE_SOURCE=""
PASSWORD_SOURCE=""

cat <<'EOF'
Hyacinth backup convergence plan
  target:       root@hyacinth (Crocus CT136)
  live source:  native Hermes runtime under /root/.hermes
  consistency:  SQLite online-backup copies only; the gateway is never paused/stopped
  staging:      /var/lib/hyacinth-backup/hermes-runtime
  repository:   rclone:gdrive_crocus:hyacinth-hermes-runtime
  schedule:     daily at 03:10 + up to 10 minutes jitter
  retention:    7 daily / 8 weekly / 12 monthly
  service:      hermes-runtime-restic-backup.service
  timer:        hermes-runtime-restic-backup.timer
  supersedes:   the retired Marigold-pull mechanism (hosts/hyacinth/scripts/backup-state.sh)
EOF

if [[ "$MODE" == dry-run ]]; then
  RUNTIME_FILE_SOURCE="$RCLONE_SOURCE" "$RUNTIME_FILE" \
    --host "$HOST" --destination /root/.config/rclone/rclone.conf --mode 0600 dry-run
  RUNTIME_FILE_SOURCE="$PASSWORD_SOURCE" "$RUNTIME_FILE" \
    --host "$HOST" --destination /root/.config/restic/hyacinth-hermes-runtime-password --mode 0600 dry-run
  echo "DRY RUN: no SSH connection, package installation, secret decryption, unit change or backup was performed."
  exit 0
fi

# shellcheck disable=SC2016 # The script is intentionally evaluated on Hyacinth.
remote_check='set -euo pipefail
systemctl is-active --quiet hermes-gateway.service
test -f /root/.hermes/state.db
test -f /root/.hermes/kanban.db
test -f /root/.hermes/verification_evidence.db
test -f /root/.hermes/response_store.db
test -f /root/.hermes/.env
test -f /root/.hermes/auth.json
test -f /root/.hermes/config.yaml
if [ -f /etc/systemd/system/hermes-runtime-restic-backup.timer ]; then
  systemctl is-enabled --quiet hermes-runtime-restic-backup.timer
  systemctl show hermes-runtime-restic-backup.timer -p ActiveState -p UnitFileState --no-pager
fi'

if [[ "$MODE" == check ]]; then
  tailscale ssh "root@$HOST" "$remote_check"
  echo "Hyacinth backup preflight/check OK"
  exit 0
fi

[[ "$CONFIRMATION" == hyacinth ]] || {
  echo "apply requires exact confirmation: $0 apply hyacinth" >&2
  exit 2
}
TIMER_WAS_ACTIVE="$(tailscale ssh "root@$HOST" 'if systemctl is-active --quiet hermes-runtime-restic-backup.timer; then echo 1; else echo 0; fi')"
[[ "$TIMER_WAS_ACTIVE" == 0 || "$TIMER_WAS_ACTIVE" == 1 ]] || { echo "invalid timer pre-state" >&2; exit 1; }
command -v sops >/dev/null || { echo "sops is required" >&2; exit 1; }
command -v op >/dev/null || { echo "op is required" >&2; exit 1; }
[[ -n "${TMUX:-}" ]] || { echo "apply requires the authenticated 1Password tmux session" >&2; exit 2; }
command -v yq >/dev/null || { echo "yq is required" >&2; exit 1; }
command -v jq >/dev/null || { echo "jq is required" >&2; exit 1; }
[[ -s "$COMMON_SECRETS" ]] || { echo "missing encrypted common secrets" >&2; exit 1; }

TMP_DIR="$(mktemp -d)"
cleanup() { rm -rf "$TMP_DIR"; }
trap cleanup EXIT
chmod 0700 "$TMP_DIR"
sops -d "$COMMON_SECRETS" >"$TMP_DIR/common.yaml"
chmod 0600 "$TMP_DIR/common.yaml"

CLIENT_ID="$(yq -er '.rclone.gdrive_crocus.client_id' "$TMP_DIR/common.yaml")"
CLIENT_SECRET="$(yq -er '.rclone.gdrive_crocus.client_secret' "$TMP_DIR/common.yaml")"
TOKEN_JSON="$(yq -er '.rclone.gdrive_crocus.token_json' "$TMP_DIR/common.yaml")"
ROOT_FOLDER_ID="$(yq -er '.rclone.gdrive_crocus.root_folder_id' "$TMP_DIR/common.yaml")"
PACER_MIN_SLEEP="$(yq -er '.rclone.gdrive_crocus.pacer_min_sleep // "200ms"' "$TMP_DIR/common.yaml")"
PACER_BURST="$(yq -er '.rclone.gdrive_crocus.pacer_burst // 1' "$TMP_DIR/common.yaml")"
RESTIC_PASSWORD="$(op read --account my.1password.eu "$RESTIC_PASSWORD_REF")"
jq -e 'type == "object" and (.refresh_token | type == "string" and length > 0)' <<<"$TOKEN_JSON" >/dev/null
[[ -n "$RESTIC_PASSWORD" ]] || { echo "empty Restic password" >&2; exit 1; }

RCLONE_SOURCE="$TMP_DIR/rclone.conf"
PASSWORD_SOURCE="$TMP_DIR/restic-password"
cat >"$RCLONE_SOURCE" <<EOF
[gdrive_crocus]
type = drive
client_id = $CLIENT_ID
client_secret = $CLIENT_SECRET
scope = drive
token = $TOKEN_JSON
root_folder_id = $ROOT_FOLDER_ID
pacer_min_sleep = $PACER_MIN_SLEEP
pacer_burst = $PACER_BURST
EOF
printf '%s\n' "$RESTIC_PASSWORD" >"$PASSWORD_SOURCE"
chmod 0600 "$RCLONE_SOURCE" "$PASSWORD_SOURCE"

RUNTIME_FILE_SOURCE="$RCLONE_SOURCE" "$RUNTIME_FILE" \
  --host "$HOST" --destination /root/.config/rclone/rclone.conf --mode 0600 apply
RUNTIME_FILE_SOURCE="$PASSWORD_SOURCE" "$RUNTIME_FILE" \
  --host "$HOST" --destination /root/.config/restic/hyacinth-hermes-runtime-password --mode 0600 apply

tailscale ssh "root@$HOST" \
  'export DEBIAN_FRONTEND=noninteractive; apt-get update; apt-get install -y --no-install-recommends restic rclone; install -d -m 0755 /usr/local/libexec /etc/hyacinth; install -d -m 0700 /var/lib/hyacinth-backup/hermes-runtime /root/.cache'

install_remote() {
  local source="$1" destination="$2" mode="$3"
  tailscale ssh "root@$HOST" \
    "set -euo pipefail; tmp=\$(mktemp '${destination}.XXXXXX'); trap 'rm -f \"\$tmp\"' EXIT; cat >\"\$tmp\"; chmod '$mode' \"\$tmp\"; mv -f \"\$tmp\" '$destination'; trap - EXIT" \
    <"$source"
}

install_remote "$BACKUP_DIR/prepare-backup-source.py" /usr/local/libexec/hyacinth-prepare-backup 0755
install_remote "$BACKUP_DIR/restic-backup.sh" /usr/local/libexec/hyacinth-restic-backup 0755
install_remote "$BACKUP_DIR/hermes-runtime-restic-backup.env" /etc/hyacinth/hermes-runtime-restic-backup.env 0644
install_remote "$BACKUP_DIR/systemd/hermes-runtime-restic-backup.service" /etc/systemd/system/hermes-runtime-restic-backup.service 0644
install_remote "$BACKUP_DIR/systemd/hermes-runtime-restic-backup.timer" /etc/systemd/system/hermes-runtime-restic-backup.timer 0644

tailscale ssh "root@$HOST" "EXPECTED_TIMER_ACTIVE='$TIMER_WAS_ACTIVE' bash -s" <<'REMOTE'
set -euo pipefail
python3 - <<"PY"
import configparser
p = "/root/.config/rclone/rclone.conf"
c = configparser.RawConfigParser()
c.read(p)
assert "gdrive_crocus" in c, "missing gdrive_crocus remote"
PY
systemctl daemon-reload
systemctl enable hermes-runtime-restic-backup.timer
systemctl is-active --quiet hermes-gateway.service
systemctl is-enabled --quiet hermes-runtime-restic-backup.timer
actual=0
systemctl is-active --quiet hermes-runtime-restic-backup.timer && actual=1
[[ "$actual" == "$EXPECTED_TIMER_ACTIVE" ]] || {
  echo "backup timer active state changed during setup" >&2
  exit 1
}
REMOTE

echo "Hyacinth backup units converged without changing the timer active state. No backup, timer activation or restore was started."
