#!/usr/bin/env bash
# shellcheck disable=SC2016 # The remote check is evaluated intentionally on Heather.
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
case "$MODE" in dry-run|check|apply) ;; *) echo "usage: $0 [dry-run|check|apply] [MIMIHOME-BACKUP-HEATHER]" >&2; exit 2 ;; esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
BACKUP_DIR="$ROOT/hosts/heather/services/mimihome/backup"
RUNTIME_FILE="$ROOT/ops/proxmox/lxc-app-host/runtime-file.sh"
HOST=heather
PASSWORD_SOURCE="${HEATHER_RESTIC_PASSWORD_SOURCE:-}"
RCLONE_SOURCE="${HEATHER_RCLONE_CONFIG_SOURCE:-}"
RCLONE_VERSION=1.74.4
RCLONE_ARCHIVE="rclone-v${RCLONE_VERSION}-linux-amd64.zip"
RCLONE_SHA256=fe435e0c36228e7c2f116a8701f01127bb1f694005fc11d1f27186c8bca4115d

cat <<'PLAN'
Heather Mimihome backup convergence plan
  live data:    /var/lib/mimihome/pocketbase
  staging:      /var/lib/mimihome-backup/source
  repository:   rclone:gdrive_capsule:mimihome (Restic encrypted)
  schedule:     daily at 04:20 UTC + up to 10 minutes jitter
  retention:    7 daily and 4 weekly snapshots
  timer:        installed but not activated before backup + restore certification
  credentials:  operator-provided mode-0600 files recovered from 1Password
PLAN

if [[ "$MODE" == dry-run ]]; then
  RUNTIME_FILE_SOURCE="$PASSWORD_SOURCE" "$RUNTIME_FILE" --host "$HOST" --destination /root/.config/restic/mimihome-password --mode 0600 dry-run
  RUNTIME_FILE_SOURCE="$RCLONE_SOURCE" "$RUNTIME_FILE" --host "$HOST" --destination /root/.config/rclone/rclone.conf --mode 0600 dry-run
  echo "DRY RUN: no SSH, credential read, package, unit, backup, timer or restore operation was performed."
  exit 0
fi

remote_check='set -euo pipefail
systemctl is-active --quiet mimihome.service
if systemctl list-unit-files mimihome-restic-backup.timer --no-legend 2>/dev/null | grep -q mimihome-restic-backup.timer; then
  test -x /usr/local/libexec/mimihome-prepare-backup-source
  test -x /usr/local/libexec/mimihome-restic-backup
  test -x /usr/local/libexec/mimihome-validate-restored-backup
  test "$(stat -c %a /root/.config/restic/mimihome-password)" = 600
  test "$(stat -c %a /root/.config/rclone/rclone.conf)" = 600
  systemctl show mimihome-restic-backup.timer -p ActiveState -p UnitFileState --no-pager
fi'
if [[ "$MODE" == check ]]; then
  tailscale ssh root@heather "$remote_check"
  echo "Heather Mimihome backup preflight/check OK"
  exit 0
fi

[[ "$CONFIRMATION" == MIMIHOME-BACKUP-HEATHER ]] || { echo "apply requires exact confirmation MIMIHOME-BACKUP-HEATHER" >&2; exit 2; }
for source in "$PASSWORD_SOURCE" "$RCLONE_SOURCE"; do
  [[ -n "$source" && -s "$source" ]] || { echo "both HEATHER_RESTIC_PASSWORD_SOURCE and HEATHER_RCLONE_CONFIG_SOURCE are required" >&2; exit 1; }
  [[ "$(stat -f %Lp "$source")" == 600 ]] || { echo "credential source files must use mode 0600" >&2; exit 1; }
done
[[ "$(wc -c <"$PASSWORD_SOURCE" | tr -d ' ')" -ge 32 ]] || { echo "Restic password is too short" >&2; exit 1; }
grep -Fxq '[gdrive_capsule]' "$RCLONE_SOURCE" || { echo "rclone source lacks the gdrive_capsule remote" >&2; exit 1; }
command -v curl >/dev/null
command -v unzip >/dev/null

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
chmod 0700 "$TMP_DIR"
curl -fsSLo "$TMP_DIR/$RCLONE_ARCHIVE" "https://downloads.rclone.org/v${RCLONE_VERSION}/${RCLONE_ARCHIVE}"
printf '%s  %s\n' "$RCLONE_SHA256" "$TMP_DIR/$RCLONE_ARCHIVE" | shasum -a 256 -c >/dev/null
unzip -q "$TMP_DIR/$RCLONE_ARCHIVE" -d "$TMP_DIR/unpacked"
RCLONE_BINARY="$(find "$TMP_DIR/unpacked" -type f -name rclone -perm -u+x | head -1)"
[[ -n "$RCLONE_BINARY" ]]

RUNTIME_FILE_SOURCE="$PASSWORD_SOURCE" "$RUNTIME_FILE" --host "$HOST" --destination /root/.config/restic/mimihome-password --mode 0600 apply
RUNTIME_FILE_SOURCE="$RCLONE_SOURCE" "$RUNTIME_FILE" --host "$HOST" --destination /root/.config/rclone/rclone.conf --mode 0600 apply

tailscale ssh root@heather 'export DEBIAN_FRONTEND=noninteractive; apt-get update >/dev/null; apt-get install -y --no-install-recommends restic sqlite3 jq python3 curl ca-certificates >/dev/null; install -d -m 0755 /usr/local/libexec /etc/mimihome; install -d -m 0700 /var/lib/mimihome-backup /root/.cache /root/.config/rclone /root/.config/restic'

install_remote() {
  local source="$1" destination="$2" mode="$3"
  tailscale ssh root@heather "set -euo pipefail; tmp=\$(mktemp '${destination}.XXXXXX'); trap 'rm -f \"\$tmp\"' EXIT; cat >\"\$tmp\"; chmod '$mode' \"\$tmp\"; mv -f \"\$tmp\" '$destination'; trap - EXIT" <"$source"
}
install_remote "$RCLONE_BINARY" /usr/local/bin/rclone 0755
install_remote "$BACKUP_DIR/prepare-backup-source.py" /usr/local/libexec/mimihome-prepare-backup-source.py 0755
install_remote "$BACKUP_DIR/prepare-backup-source.sh" /usr/local/libexec/mimihome-prepare-backup-source 0755
install_remote "$BACKUP_DIR/restic-backup.sh" /usr/local/libexec/mimihome-restic-backup 0755
install_remote "$BACKUP_DIR/validate-restored-backup.py" /usr/local/libexec/mimihome-validate-restored-backup 0755
install_remote "$BACKUP_DIR/mimihome-restic-backup.env" /etc/mimihome/mimihome-restic-backup.env 0644
install_remote "$BACKUP_DIR/mimihome-restic-backup.service" /etc/systemd/system/mimihome-restic-backup.service 0644
install_remote "$BACKUP_DIR/mimihome-restic-backup.timer" /etc/systemd/system/mimihome-restic-backup.timer 0644

tailscale ssh root@heather "set -euo pipefail; systemctl daemon-reload; rclone version | sed -n '1p' | grep -Fx 'rclone v$RCLONE_VERSION'; systemctl is-active --quiet mimihome.service; if ! systemctl is-enabled --quiet mimihome-restic-backup.timer 2>/dev/null; then ! systemctl is-active --quiet mimihome-restic-backup.timer; fi"
echo "Backup runtime converged without starting a backup or activating the timer."
