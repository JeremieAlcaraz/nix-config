#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
case "$MODE" in
  dry-run|check|apply) ;;
  *) echo "usage: $0 [dry-run|check|apply] [anemone]" >&2; exit 2 ;;
esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
BACKUP_DIR="$ROOT/hosts/anemone/services/mimifit/backup"
SECRETS_FILE="${ANEMONE_MIMIFIT_SECRETS_FILE:-$ROOT/hosts/anemone/services/mimifit/secrets/mimifit.yaml}"
RUNTIME_FILE="$ROOT/ops/proxmox/lxc-app-host/runtime-file.sh"
RCLONE_ROLLOUT="$ROOT/hosts/daisy/scripts/restic-rclone-rollout.sh"
HOST="anemone"
PASSWORD_SOURCE=""

cat <<'PLAN'
Anemone MimiFit backup convergence plan
  live data:    /var/lib/mimifit/pb_data
  staging:      /var/lib/mimifit-backup/source
  repository:   rclone:gdrive_capsule:anemone-mimifit (Restic encrypted)
  schedule:     daily at 02:20 + up to 10 minutes jitter
  retention:    7 daily and 4 weekly snapshots
  service:      mimifit-restic-backup.service
  timer:        mimifit-restic-backup.timer
PLAN

if [[ "$MODE" = dry-run ]]; then
  RUNTIME_FILE_SOURCE="$PASSWORD_SOURCE" "$RUNTIME_FILE" \
    --host "$HOST" --destination /root/.config/restic/mimifit-password --mode 0600 dry-run
  DAISY_RESTIC_PASSWORD_FILE=/root/.config/restic/mimifit-password \
  DAISY_RCLONE_PATH=anemone-mimifit \
    "$RCLONE_ROLLOUT" "$HOST" dry-run
  echo "DRY RUN: no SSH, secret decryption, package, unit, backup or restore operation was performed."
  exit 0
fi

remote_check='set -euo pipefail
systemctl is-active --quiet mimifit-pocketbase.service
if systemctl list-unit-files mimifit-restic-backup.timer --no-legend 2>/dev/null | grep -q mimifit-restic-backup.timer; then
  systemctl is-enabled --quiet mimifit-restic-backup.timer
  test -x /usr/local/libexec/mimifit-prepare-backup-source
  test -x /usr/local/libexec/mimifit-restic-backup
  test -x /usr/local/libexec/mimifit-validate-restored-backup
  test "$(stat -c %a /root/.config/restic/mimifit-password)" = 600
  systemctl show mimifit-restic-backup.timer -p ActiveState -p UnitFileState --no-pager
fi'

if [[ "$MODE" = check ]]; then
  tailscale ssh "root@$HOST" "$remote_check"
  echo "Anemone MimiFit backup preflight/check OK"
  exit 0
fi

[[ "$CONFIRMATION" = anemone ]] || {
  echo "apply requires exact confirmation: $0 apply anemone" >&2
  exit 2
}
command -v sops >/dev/null || { echo "sops is required" >&2; exit 1; }
command -v yq >/dev/null || { echo "yq is required" >&2; exit 1; }
[[ -s "$SECRETS_FILE" ]] || { echo "missing encrypted MimiFit backup secrets" >&2; exit 1; }

TIMER_WAS_ACTIVE="$(tailscale ssh "root@$HOST" 'if systemctl is-active --quiet mimifit-restic-backup.timer; then echo 1; else echo 0; fi')"
[[ "$TIMER_WAS_ACTIVE" = 0 || "$TIMER_WAS_ACTIVE" = 1 ]] || { echo "invalid timer pre-state" >&2; exit 1; }

TMP_DIR="$(mktemp -d)"
cleanup() { rm -rf "$TMP_DIR"; }
trap cleanup EXIT
chmod 0700 "$TMP_DIR"
sops -d "$SECRETS_FILE" >"$TMP_DIR/mimifit.yaml"
chmod 0600 "$TMP_DIR/mimifit.yaml"
RESTIC_CREDENTIAL="$(yq -er '.backup.restic_password' "$TMP_DIR/mimifit.yaml")"
[[ ${#RESTIC_CREDENTIAL} -ge 32 ]] || { echo "Restic password is too short" >&2; exit 1; }
PASSWORD_SOURCE="$TMP_DIR/restic-password"
printf '%s\n' "$RESTIC_CREDENTIAL" >"$PASSWORD_SOURCE"
unset RESTIC_CREDENTIAL
chmod 0600 "$PASSWORD_SOURCE"

RUNTIME_FILE_SOURCE="$PASSWORD_SOURCE" "$RUNTIME_FILE" \
  --host "$HOST" --destination /root/.config/restic/mimifit-password --mode 0600 apply

tailscale ssh "root@$HOST" \
  'export DEBIAN_FRONTEND=noninteractive; apt-get update >/dev/null; apt-get install -y --no-install-recommends restic sqlite3 jq python3 curl ca-certificates >/dev/null; install -d -m 0755 /usr/local/libexec /etc/mimifit; install -d -m 0700 /var/lib/mimifit-backup /root/.cache'

DAISY_RESTIC_PASSWORD_FILE=/root/.config/restic/mimifit-password \
DAISY_RCLONE_PATH=anemone-mimifit \
  "$RCLONE_ROLLOUT" "$HOST" apply

install_remote() {
  local source="$1" destination="$2" mode="$3"
  tailscale ssh "root@$HOST" \
    "set -euo pipefail; tmp=\$(mktemp '${destination}.XXXXXX'); trap 'rm -f \"\$tmp\"' EXIT; cat >\"\$tmp\"; chmod '$mode' \"\$tmp\"; mv -f \"\$tmp\" '$destination'; trap - EXIT" \
    <"$source"
}

install_remote "$BACKUP_DIR/prepare-backup-source.py" /usr/local/libexec/mimifit-prepare-backup-source.py 0755
install_remote "$BACKUP_DIR/prepare-backup-source.sh" /usr/local/libexec/mimifit-prepare-backup-source 0755
install_remote "$BACKUP_DIR/restic-backup.sh" /usr/local/libexec/mimifit-restic-backup 0755
install_remote "$BACKUP_DIR/validate-restored-backup.py" /usr/local/libexec/mimifit-validate-restored-backup 0755
install_remote "$BACKUP_DIR/mimifit-restic-backup.env" /etc/mimifit/mimifit-restic-backup.env 0644
install_remote "$BACKUP_DIR/systemd/mimifit-restic-backup.service" /etc/systemd/system/mimifit-restic-backup.service 0644
install_remote "$BACKUP_DIR/systemd/mimifit-restic-backup.timer" /etc/systemd/system/mimifit-restic-backup.timer 0644

tailscale ssh "root@$HOST" "EXPECTED_TIMER_ACTIVE='$TIMER_WAS_ACTIVE' bash -s" <<'REMOTE'
set -euo pipefail
systemctl daemon-reload
systemctl enable mimifit-restic-backup.timer >/dev/null
systemctl is-active --quiet mimifit-pocketbase.service
systemctl is-enabled --quiet mimifit-restic-backup.timer
actual=0
systemctl is-active --quiet mimifit-restic-backup.timer && actual=1
[[ "$actual" = "$EXPECTED_TIMER_ACTIVE" ]] || {
  echo "backup timer active state changed during setup" >&2
  exit 1
}
REMOTE

echo "Backup units converged without starting a backup or changing the timer active state."
