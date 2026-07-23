#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
case "$MODE" in
  dry-run|check|apply) ;;
  *) echo "usage: $0 [dry-run|check|apply] [bellflower]" >&2; exit 2 ;;
esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
BACKUP_DIR="$ROOT/hosts/bellflower/services/matrix-gmessages/backup"
RUNTIME_FILE="$ROOT/ops/proxmox/lxc-app-host/runtime-file.sh"
COMMON_SECRETS="${CROCUS_COMMON_SECRETS_FILE:-$ROOT/secrets/common.yaml}"
WORKLOAD_SECRETS="${BELLFLOWER_BACKUP_SECRETS_FILE:-$ROOT/hosts/bellflower/services/matrix-gmessages/secrets/matrix-gmessages.yaml}"
HOST="bellflower"
RCLONE_SOURCE=""
PASSWORD_SOURCE=""

cat <<'EOF'
Bellflower backup convergence plan
  target:       root@bellflower (Crocus CT116)
  live sources: Tuwunel RocksDB/media + gmessages SQLite/config/registration/login + appservices/TLS
  consistency:  pause matrix-gmessages and matrix-tuwunel only while staging files
  staging:      /var/lib/bellflower-backup/matrix-gmessages
  repository:   rclone:gdrive_crocus:bellflower-matrix-gmessages
  schedule:     daily at 01:50 + up to 10 minutes jitter
  retention:    7 daily snapshots
  service:      matrix-gmessages-restic-backup.service
  timer:        matrix-gmessages-restic-backup.timer
EOF

if [[ "$MODE" == dry-run ]]; then
  RUNTIME_FILE_SOURCE="$RCLONE_SOURCE" "$RUNTIME_FILE" \
    --host "$HOST" --destination /root/.config/rclone/rclone.conf --mode 0600 dry-run
  RUNTIME_FILE_SOURCE="$PASSWORD_SOURCE" "$RUNTIME_FILE" \
    --host "$HOST" --destination /root/.config/restic/bellflower-matrix-gmessages-password --mode 0600 dry-run
  echo "DRY RUN: no SSH connection, package installation, secret decryption, unit change or backup was performed."
  exit 0
fi

# shellcheck disable=SC2016 # The script is intentionally evaluated on Bellflower.
remote_check='set -euo pipefail
[[ "$(nerdctl inspect -f "{{.State.Status}}" matrix-tuwunel)" == running ]]
[[ "$(nerdctl inspect -f "{{.State.Status}}" matrix-gmessages)" == running ]]
test -d /opt/matrix/runtime/tuwunel-data
test -d /opt/matrix/runtime/appservices
test -f /opt/matrix/bridges/gmessages/data/gmessages.db
test -d /opt/matrix/bridges/gmessages/config
test -d /opt/matrix/bridges/gmessages/registration
test -d /opt/matrix/runtime/gmessages-login
if [ -f /etc/systemd/system/matrix-gmessages-restic-backup.timer ]; then
  systemctl is-enabled --quiet matrix-gmessages-restic-backup.timer
  systemctl show matrix-gmessages-restic-backup.timer -p ActiveState -p UnitFileState --no-pager
fi'

if [[ "$MODE" == check ]]; then
  tailscale ssh "root@$HOST" "$remote_check"
  echo "Bellflower backup preflight/check OK"
  exit 0
fi

[[ "$CONFIRMATION" == bellflower ]] || {
  echo "apply requires exact confirmation: $0 apply bellflower" >&2
  exit 2
}
TIMER_WAS_ACTIVE="$(tailscale ssh "root@$HOST" 'if systemctl is-active --quiet matrix-gmessages-restic-backup.timer; then echo 1; else echo 0; fi')"
[[ "$TIMER_WAS_ACTIVE" == 0 || "$TIMER_WAS_ACTIVE" == 1 ]] || { echo "invalid timer pre-state" >&2; exit 1; }
command -v sops >/dev/null || { echo "sops is required" >&2; exit 1; }
command -v yq >/dev/null || { echo "yq is required" >&2; exit 1; }
command -v jq >/dev/null || { echo "jq is required" >&2; exit 1; }
[[ -s "$COMMON_SECRETS" ]] || { echo "missing encrypted common secrets" >&2; exit 1; }
[[ -s "$WORKLOAD_SECRETS" ]] || { echo "missing encrypted Bellflower backup secrets" >&2; exit 1; }

TMP_DIR="$(mktemp -d)"
cleanup() { rm -rf "$TMP_DIR"; }
trap cleanup EXIT
chmod 0700 "$TMP_DIR"
sops -d "$COMMON_SECRETS" >"$TMP_DIR/common.yaml"
sops -d "$WORKLOAD_SECRETS" >"$TMP_DIR/matrix-gmessages.yaml"
chmod 0600 "$TMP_DIR/common.yaml" "$TMP_DIR/matrix-gmessages.yaml"

CLIENT_ID="$(yq -er '.rclone.gdrive_crocus.client_id' "$TMP_DIR/common.yaml")"
CLIENT_SECRET="$(yq -er '.rclone.gdrive_crocus.client_secret' "$TMP_DIR/common.yaml")"
TOKEN_JSON="$(yq -er '.rclone.gdrive_crocus.token_json' "$TMP_DIR/common.yaml")"
ROOT_FOLDER_ID="$(yq -er '.rclone.gdrive_crocus.root_folder_id' "$TMP_DIR/common.yaml")"
PACER_MIN_SLEEP="$(yq -er '.rclone.gdrive_crocus.pacer_min_sleep // "200ms"' "$TMP_DIR/common.yaml")"
PACER_BURST="$(yq -er '.rclone.gdrive_crocus.pacer_burst // 1' "$TMP_DIR/common.yaml")"
RESTIC_PASSWORD="$(yq -er '.backup.restic_password' "$TMP_DIR/matrix-gmessages.yaml")"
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
  --host "$HOST" --destination /root/.config/restic/bellflower-matrix-gmessages-password --mode 0600 apply

tailscale ssh "root@$HOST" \
  'export DEBIAN_FRONTEND=noninteractive; apt-get update; apt-get install -y --no-install-recommends restic rclone; install -d -m 0755 /usr/local/libexec /etc/bellflower; install -d -m 0700 /var/lib/bellflower-backup/matrix-gmessages /root/.cache'

install_remote() {
  local source="$1" destination="$2" mode="$3"
  tailscale ssh "root@$HOST" \
    "set -euo pipefail; tmp=\$(mktemp '${destination}.XXXXXX'); trap 'rm -f \"\$tmp\"' EXIT; cat >\"\$tmp\"; chmod '$mode' \"\$tmp\"; mv -f \"\$tmp\" '$destination'; trap - EXIT" \
    <"$source"
}

install_remote "$BACKUP_DIR/prepare-backup-source.py" /usr/local/libexec/bellflower-prepare-backup 0755
install_remote "$BACKUP_DIR/restic-backup.sh" /usr/local/libexec/bellflower-restic-backup 0755
install_remote "$BACKUP_DIR/matrix-gmessages-restic-backup.env" /etc/bellflower/matrix-gmessages-restic-backup.env 0644
install_remote "$BACKUP_DIR/systemd/matrix-gmessages-restic-backup.service" /etc/systemd/system/matrix-gmessages-restic-backup.service 0644
install_remote "$BACKUP_DIR/systemd/matrix-gmessages-restic-backup.timer" /etc/systemd/system/matrix-gmessages-restic-backup.timer 0644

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
systemctl enable matrix-gmessages-restic-backup.timer
[[ "$(nerdctl inspect -f "{{.State.Status}}" matrix-tuwunel)" == running ]]
[[ "$(nerdctl inspect -f "{{.State.Status}}" matrix-gmessages)" == running ]]
systemctl is-enabled --quiet matrix-gmessages-restic-backup.timer
actual=0
systemctl is-active --quiet matrix-gmessages-restic-backup.timer && actual=1
[[ "$actual" == "$EXPECTED_TIMER_ACTIVE" ]] || {
  echo "backup timer active state changed during setup" >&2
  exit 1
}
REMOTE

echo "Bellflower backup units converged without changing the timer active state. No backup, timer activation or restore was started."
