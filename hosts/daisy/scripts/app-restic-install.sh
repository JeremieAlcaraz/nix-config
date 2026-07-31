#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: app-restic-install.sh <app> <ct-host> <source> <repo> <schedule> [dry-run|apply]

Installs a Daisy app restic backup service+timer into an existing CT.
Set RESTIC_PRE_BACKUP to an absolute remote executable when a transactional
snapshot preparation step must run before Restic.
Example:
  ./hosts/daisy/scripts/app-restic-install.sh memos violet /opt/daisy-apps/memos/data rclone:gdrive_capsule:memos '*-*-* 02:00:00' apply
EOF
}

APP="${1:-}"
CT_HOST="${2:-}"
SOURCE="${3:-}"
REPO="${4:-}"
SCHEDULE="${5:-}"
MODE="${6:-dry-run}"

case "${MODE}" in
  dry-run|apply) ;;
  *) echo "Invalid mode: ${MODE}. Use dry-run or apply." >&2; exit 2 ;;
esac

if [[ -z "${APP}" || -z "${CT_HOST}" || -z "${SOURCE}" || -z "${REPO}" || -z "${SCHEDULE}" ]]; then
  usage >&2
  exit 2
fi

if [[ ! "${APP}" =~ ^[a-z][a-z0-9-]*$ ]]; then
  echo "Invalid app name: ${APP}" >&2
  exit 2
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
"$ROOT/hosts/daisy/scripts/resolve-app-dir.sh" "$APP" "$CT_HOST" >/dev/null
BACKUP_SCRIPT="${ROOT}/hosts/daisy/scripts/app-restic-backup.sh"
PROGRESS_SCRIPT="${ROOT}/hosts/daisy/scripts/app-restic-json-progress.sh"
TRIGGER_SCRIPT="${ROOT}/hosts/daisy/scripts/app-restic-trigger-remote.sh"
LOCK_DIAGNOSTIC_SCRIPT="${ROOT}/hosts/daisy/scripts/app-restic-lock-diagnostics.sh"
REMOTE_SHARED="/opt/daisy-apps/_shared"
REMOTE_APP="/opt/daisy-apps/${APP}"
SERVICE="${APP}-restic-backup.service"
TIMER="${APP}-restic-backup.timer"
RETRY_COUNT=3
RETRY_DELAY="15m"
START_LIMIT_INTERVAL="2h"
START_LIMIT_BURST=$((RETRY_COUNT + 1))
RESTIC_HOST="${CT_HOST}"
PRE_BACKUP="${RESTIC_PRE_BACKUP:-}"
[[ -z "$PRE_BACKUP" || "$PRE_BACKUP" == /* ]] || { echo "RESTIC_PRE_BACKUP must be an absolute remote path" >&2; exit 2; }
PRE_BACKUP_LINE=""
[[ -z "$PRE_BACKUP" ]] || PRE_BACKUP_LINE="ExecStartPre=$PRE_BACKUP"

if [[ "${MODE}" != "apply" ]]; then
  cat <<EOF
DRY RUN: would install restic backup timer on root@${CT_HOST}

App: ${APP}
Source: ${SOURCE}
Repo: ${REPO}
Restic host: ${RESTIC_HOST}
Schedule: ${SCHEDULE} (+ RandomizedDelaySec=5m)
Pre-backup: ${PRE_BACKUP:-none}
Retry policy: ${RETRY_COUNT} retries every ${RETRY_DELAY} (start limit: ${START_LIMIT_BURST} attempts per ${START_LIMIT_INTERVAL})
Service: ${SERVICE}
Timer: ${TIMER}
Cache: /root/.cache/restic (root:root 0700)
Status: /var/lib/${APP}-restic-backup/{progress,status}.json (0600)

Apply with:
  ./hosts/daisy/scripts/app-restic-install.sh ${APP} ${CT_HOST} ${SOURCE} ${REPO} '${SCHEDULE}' apply
EOF
  exit 0
fi

ssh -o BatchMode=yes -o ConnectTimeout=10 "root@${CT_HOST}" "if ! command -v restic >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1; then export DEBIAN_FRONTEND=noninteractive; apt-get update; apt-get install -y --no-install-recommends restic jq; fi; install -d -o root -g root -m 0755 '${REMOTE_SHARED}' '${REMOTE_APP}'; install -d -o root -g root -m 0700 /root/.cache/restic '/var/lib/${APP}-restic-backup'"
scp -q "${BACKUP_SCRIPT}" "root@${CT_HOST}:${REMOTE_SHARED}/restic-backup.sh"
scp -q "${PROGRESS_SCRIPT}" "root@${CT_HOST}:${REMOTE_SHARED}/restic-json-progress.sh"
scp -q "${TRIGGER_SCRIPT}" "root@${CT_HOST}:${REMOTE_SHARED}/restic-trigger.sh"
scp -q "${LOCK_DIAGNOSTIC_SCRIPT}" "root@${CT_HOST}:${REMOTE_SHARED}/restic-lock-diagnostics.sh"
ssh -o BatchMode=yes -o ConnectTimeout=10 "root@${CT_HOST}" "chmod 0755 '${REMOTE_SHARED}/restic-backup.sh' '${REMOTE_SHARED}/restic-json-progress.sh' '${REMOTE_SHARED}/restic-trigger.sh' '${REMOTE_SHARED}/restic-lock-diagnostics.sh'"
if [[ -n "$PRE_BACKUP" ]]; then
  ssh -o BatchMode=yes -o ConnectTimeout=10 "root@${CT_HOST}" "test -x '$PRE_BACKUP'" || {
    echo "declared pre-backup executable is missing on $CT_HOST: $PRE_BACKUP" >&2
    exit 1
  }
fi

ssh -o BatchMode=yes -o ConnectTimeout=10 "root@${CT_HOST}" "cat > '${REMOTE_APP}/restic-excludes.txt' <<EOF
.env
.env.*
*.env
*.env.*
restic-backup.env
EOF
cat > '${REMOTE_APP}/restic-backup.env' <<EOF
APP_NAME=${APP}
RESTIC_REPO=${REPO}
RESTIC_SOURCE=${SOURCE}
RESTIC_HOST=${RESTIC_HOST}
RESTIC_TAGS=${APP} daisy
KEEP_DAILY=7
RESTIC_PASSWORD_FILE=/root/.config/restic/password
HOME=/root
XDG_CACHE_HOME=/root/.cache
RESTIC_CACHE_DIR=/root/.cache/restic
STATE_DIR=/var/lib/${APP}-restic-backup
PROGRESS_FILE=/var/lib/${APP}-restic-backup/progress.json
STATUS_FILE=/var/lib/${APP}-restic-backup/status.json
LOCK_STATUS_FILE=/var/lib/${APP}-restic-backup/locks.json
PROGRESS_PARSER=${REMOTE_SHARED}/restic-json-progress.sh
LOCK_DIAGNOSTIC=${REMOTE_SHARED}/restic-lock-diagnostics.sh
PROGRESS_INTERVAL_SECONDS=30
RESTIC_PROGRESS_FPS=0.1
LOG_FILE=/var/log/${APP}-restic-backup.log
EXCLUDES_FILE=${REMOTE_APP}/restic-excludes.txt
EOF
chmod 0644 '${REMOTE_APP}/restic-backup.env' '${REMOTE_APP}/restic-excludes.txt'"

ssh -o BatchMode=yes -o ConnectTimeout=10 "root@${CT_HOST}" "cat > /etc/systemd/system/${SERVICE} <<EOF
[Unit]
Description=Restic backup for Daisy app ${APP}
Wants=network-online.target
After=network-online.target
StartLimitIntervalSec=${START_LIMIT_INTERVAL}
StartLimitBurst=${START_LIMIT_BURST}

[Service]
Type=oneshot
UMask=0077
EnvironmentFile=${REMOTE_APP}/restic-backup.env
ExecStart=${REMOTE_SHARED}/restic-backup.sh
Restart=on-failure
RestartPreventExitStatus=4
RestartSec=${RETRY_DELAY}
EOF
cat > /etc/systemd/system/${TIMER} <<EOF
[Unit]
Description=Daily restic backup timer for Daisy app ${APP}

[Timer]
OnCalendar=${SCHEDULE}
RandomizedDelaySec=5m
Persistent=true
Unit=${SERVICE}

[Install]
WantedBy=timers.target
EOF
install -d -o root -g root -m 0755 '/etc/systemd/system/${SERVICE}.d'
rm -f '/etc/systemd/system/${SERVICE}.d/prepare.conf'
cat > '/etc/systemd/system/${SERVICE}.d/99-daisy-restic-pre-backup.conf' <<EOF
[Service]
ExecStartPre=
${PRE_BACKUP_LINE}
EOF
chmod 0644 '/etc/systemd/system/${SERVICE}.d/99-daisy-restic-pre-backup.conf'
systemctl daemon-reload
systemctl enable --now '${TIMER}'
test \"\$(stat -c %a /root/.cache/restic)\" = 700
test \"\$(stat -c %U:%G /root/.cache/restic)\" = root:root
test \"\$(stat -c %a '/var/lib/${APP}-restic-backup')\" = 700
systemctl list-timers '${TIMER}' --no-pager"
