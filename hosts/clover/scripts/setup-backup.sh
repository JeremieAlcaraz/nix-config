#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
case "$MODE" in
  dry-run|check|apply) ;;
  *) echo "usage: $0 [dry-run|check|apply] [clover]" >&2; exit 2 ;;
esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
BACKUP_DIR="$ROOT/hosts/clover/services/cliproxyapi/backup"
RUNTIME_FILE="$ROOT/ops/proxmox/lxc-app-host/runtime-file.sh"
COMMON_SECRETS="${CROCUS_COMMON_SECRETS_FILE:-$ROOT/secrets/common.yaml}"
WORKLOAD_SECRETS="${CLOVER_BACKUP_SECRETS_FILE:-$ROOT/hosts/clover/services/cliproxyapi/secrets/cliproxyapi.yaml}"
HOST="clover"
RCLONE_SOURCE=""
PASSWORD_SOURCE=""

cat <<'EOF'
Clover backup convergence plan
  target:       root@clover (Crocus CT115)
  live sources: /etc/cliproxyapi/config.yaml + /var/lib/cliproxyapi/auth (excluding logs)
  staging:      /var/lib/clover-backup/cliproxyapi
  repository:   rclone:gdrive_crocus:clover-cliproxyapi
  schedule:     daily at 01:30 + up to 10 minutes jitter
  retention:    7 daily snapshots
  service:      cliproxyapi-restic-backup.service
  timer:        cliproxyapi-restic-backup.timer
EOF

if [[ "$MODE" == dry-run ]]; then
  RUNTIME_FILE_SOURCE="$RCLONE_SOURCE" "$RUNTIME_FILE" \
    --host "$HOST" --destination /root/.config/rclone/rclone.conf --mode 0600 dry-run
  RUNTIME_FILE_SOURCE="$PASSWORD_SOURCE" "$RUNTIME_FILE" \
    --host "$HOST" --destination /root/.config/restic/clover-cliproxyapi-password --mode 0600 dry-run
  echo "DRY RUN: no SSH connection, package installation, secret decryption, unit change or backup was performed."
  exit 0
fi

remote_check='set -euo pipefail
systemctl is-active --quiet cliproxyapi-codex.service
test -s /etc/cliproxyapi/config.yaml
test -d /var/lib/cliproxyapi/auth
python3 - <<"PY"
from pathlib import Path
import json
root = Path("/var/lib/cliproxyapi/auth")
files = [p for p in root.rglob("*.json") if "logs" not in p.relative_to(root).parts]
assert files, "no non-log JSON auth state"
for path in files:
    with path.open() as stream:
        json.load(stream)
PY
if [ -f /etc/systemd/system/cliproxyapi-restic-backup.timer ]; then
  systemctl is-enabled --quiet cliproxyapi-restic-backup.timer
  systemctl show cliproxyapi-restic-backup.timer -p ActiveState -p UnitFileState --no-pager
fi'

if [[ "$MODE" == check ]]; then
  tailscale ssh "root@$HOST" "$remote_check"
  echo "Clover backup preflight/check OK"
  exit 0
fi

[[ "$CONFIRMATION" == clover ]] || {
  echo "apply requires exact confirmation: $0 apply clover" >&2
  exit 2
}
TIMER_WAS_ACTIVE="$(tailscale ssh "root@$HOST" 'if systemctl is-active --quiet cliproxyapi-restic-backup.timer; then echo 1; else echo 0; fi')"
[[ "$TIMER_WAS_ACTIVE" == 0 || "$TIMER_WAS_ACTIVE" == 1 ]] || { echo "invalid timer pre-state" >&2; exit 1; }
command -v sops >/dev/null || { echo "sops is required" >&2; exit 1; }
command -v yq >/dev/null || { echo "yq is required" >&2; exit 1; }
command -v jq >/dev/null || { echo "jq is required" >&2; exit 1; }
[[ -s "$COMMON_SECRETS" ]] || { echo "missing encrypted common secrets" >&2; exit 1; }
[[ -s "$WORKLOAD_SECRETS" ]] || { echo "missing encrypted Clover backup secrets" >&2; exit 1; }

TMP_DIR="$(mktemp -d)"
cleanup() { rm -rf "$TMP_DIR"; }
trap cleanup EXIT
chmod 0700 "$TMP_DIR"
sops -d "$COMMON_SECRETS" >"$TMP_DIR/common.yaml"
sops -d "$WORKLOAD_SECRETS" >"$TMP_DIR/cliproxyapi.yaml"
chmod 0600 "$TMP_DIR/common.yaml" "$TMP_DIR/cliproxyapi.yaml"

CLIENT_ID="$(yq -er '.rclone.gdrive_crocus.client_id' "$TMP_DIR/common.yaml")"
CLIENT_SECRET="$(yq -er '.rclone.gdrive_crocus.client_secret' "$TMP_DIR/common.yaml")"
TOKEN_JSON="$(yq -er '.rclone.gdrive_crocus.token_json' "$TMP_DIR/common.yaml")"
ROOT_FOLDER_ID="$(yq -er '.rclone.gdrive_crocus.root_folder_id' "$TMP_DIR/common.yaml")"
PACER_MIN_SLEEP="$(yq -er '.rclone.gdrive_crocus.pacer_min_sleep // "200ms"' "$TMP_DIR/common.yaml")"
PACER_BURST="$(yq -er '.rclone.gdrive_crocus.pacer_burst // 1' "$TMP_DIR/common.yaml")"
RESTIC_PASSWORD="$(yq -er '.backup.restic_password' "$TMP_DIR/cliproxyapi.yaml")"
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
  --host "$HOST" --destination /root/.config/restic/clover-cliproxyapi-password --mode 0600 apply

tailscale ssh "root@$HOST" \
  'export DEBIAN_FRONTEND=noninteractive; apt-get update; apt-get install -y --no-install-recommends restic rclone; install -d -m 0755 /usr/local/libexec /etc/clover; install -d -m 0700 /var/lib/clover-backup/cliproxyapi /root/.cache'

install_remote() {
  local source="$1" destination="$2" mode="$3"
  tailscale ssh "root@$HOST" \
    "set -euo pipefail; tmp=\$(mktemp '${destination}.XXXXXX'); trap 'rm -f \"\$tmp\"' EXIT; cat >\"\$tmp\"; chmod '$mode' \"\$tmp\"; mv -f \"\$tmp\" '$destination'; trap - EXIT" \
    <"$source"
}

install_remote "$BACKUP_DIR/prepare-backup-source.py" /usr/local/libexec/clover-prepare-backup 0755
install_remote "$BACKUP_DIR/restic-backup.sh" /usr/local/libexec/clover-restic-backup 0755
install_remote "$BACKUP_DIR/cliproxyapi-restic-backup.env" /etc/clover/cliproxyapi-restic-backup.env 0644
install_remote "$BACKUP_DIR/systemd/cliproxyapi-restic-backup.service" /etc/systemd/system/cliproxyapi-restic-backup.service 0644
install_remote "$BACKUP_DIR/systemd/cliproxyapi-restic-backup.timer" /etc/systemd/system/cliproxyapi-restic-backup.timer 0644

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
systemctl enable cliproxyapi-restic-backup.timer
systemctl is-active --quiet cliproxyapi-codex.service
systemctl is-enabled --quiet cliproxyapi-restic-backup.timer
actual=0
systemctl is-active --quiet cliproxyapi-restic-backup.timer && actual=1
[[ "$actual" == "$EXPECTED_TIMER_ACTIVE" ]] || {
  echo "backup timer active state changed during setup" >&2
  exit 1
}
REMOTE

echo "Clover backup units converged without changing the timer active state. No backup, timer activation or restore was started."
