#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: app-restic-status.sh <app> <ct-host> [repo]

Shows timer status and recent snapshots for a Daisy app CT.
EOF
}

APP="${1:-}"
CT_HOST="${2:-}"
REPO="${3:-rclone:gdrive_capsule:${APP}}"

if [[ -z "${APP}" || -z "${CT_HOST}" ]]; then
  usage >&2
  exit 2
fi
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
"$ROOT/hosts/daisy/scripts/resolve-app-dir.sh" "$APP" "$CT_HOST" >/dev/null

ssh -o BatchMode=yes -o ConnectTimeout=10 "root@${CT_HOST}" "set -euo pipefail
HOSTNAME=\$(hostname -s)
echo '== timer =='
systemctl list-timers '${APP}-restic-backup.timer' --no-pager || true
echo
echo '== last service status =='
systemctl status '${APP}-restic-backup.service' --no-pager -l || true
echo
echo '== retry state =='
systemctl show '${APP}-restic-backup.service' \
  -p ActiveState \
  -p SubState \
  -p Result \
  -p NRestarts \
  -p Restart \
  -p RestartUSec \
  -p StartLimitBurst \
  -p StartLimitIntervalUSec \
  --no-pager
echo
echo '== recent snapshots =='
timeout 60 env RESTIC_PASSWORD_FILE=/root/.config/restic/password restic snapshots --no-lock --repo '${REPO}' --host \"\${HOSTNAME}\" --compact | tail -12
"
