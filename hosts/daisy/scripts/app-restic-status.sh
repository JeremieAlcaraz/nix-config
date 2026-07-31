#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: app-restic-status.sh <app> <ct-host> [repo]

Shows timer/service state, current machine-readable progress, the final status
artifact and recent snapshots for a Daisy app CT.
EOF
}

APP="${1:-}"
CT_HOST="${2:-}"
REPO="${3:-rclone:gdrive_capsule:${APP}}"

if [[ -z "$APP" || -z "$CT_HOST" ]]; then usage >&2; exit 2; fi
[[ "$APP" =~ ^[a-z][a-z0-9-]*$ ]] || { echo "Invalid app name: $APP" >&2; exit 2; }
[[ "$CT_HOST" =~ ^[a-z][a-z0-9-]*$ ]] || { echo "Invalid CT host: $CT_HOST" >&2; exit 2; }
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
"$ROOT/hosts/daisy/scripts/resolve-app-dir.sh" "$APP" "$CT_HOST" >/dev/null

ssh -o BatchMode=yes -o ConnectTimeout=10 "root@${CT_HOST}" "APP='$APP' REPO='$REPO' bash -s" <<'REMOTE'
set -euo pipefail
service="${APP}-restic-backup.service"
timer="${APP}-restic-backup.timer"
state_dir="/var/lib/${APP}-restic-backup"
progress_file="${state_dir}/progress.json"
status_file="${state_dir}/status.json"
locks_file="${state_dir}/locks.json"
cache_dir=/root/.cache/restic
hostname="$(hostname -s)"

echo '== timer =='
systemctl list-timers "$timer" --no-pager || true
echo
echo '== service state =='
systemctl show "$service" \
  -p ActiveState -p SubState -p Result -p ExecMainCode -p ExecMainStatus -p NRestarts -p Restart -p RestartUSec \
  -p StartLimitBurst -p StartLimitIntervalUSec --no-pager || true

echo
echo '== current progress =='
if [[ -s "$progress_file" ]] && jq -e . "$progress_file" >/dev/null 2>&1; then
  stat -c 'mode=%a owner=%U:%G updated=%y' "$progress_file"
  jq '{state,phase,updated_at,seconds_elapsed,seconds_remaining,percent_done,files_done,total_files,bytes_done,total_bytes,error_count}' "$progress_file"
else
  echo 'No machine-readable progress artifact is available yet.'
fi

echo
echo '== final status =='
if [[ -s "$status_file" ]] && jq -e . "$status_file" >/dev/null 2>&1; then
  stat -c 'mode=%a owner=%U:%G updated=%y' "$status_file"
  jq '{state,completed_at,finished_at,snapshot_id,total_files_processed,total_bytes_processed,data_added,data_added_packed,total_duration,prune_state,exit_code}' "$status_file"
else
  echo 'No final status artifact is available yet.'
fi

echo
echo '== lock diagnostics =='
if [[ -s "$locks_file" ]] && jq -e . "$locks_file" >/dev/null 2>&1; then
  stat -c 'mode=%a owner=%U:%G updated=%y' "$locks_file"
  jq '{generated_at,any_backup_process_running,lock_count,locks}' "$locks_file"
else
  echo 'No retained lock diagnostic is available.'
fi
if [[ -x /opt/daisy-apps/_shared/restic-lock-diagnostics.sh ]]; then
  echo "Refresh diagnostics with: just daisy-app-restic-locks $APP $hostname"
fi

echo
echo '== cache =='
if [[ -d "$cache_dir" ]]; then
  stat -c 'path=%n mode=%a owner=%U:%G' "$cache_dir"
else
  echo "Missing cache directory: $cache_dir"
fi

echo
echo '== recent snapshots =='
timeout 60 env RESTIC_PASSWORD_FILE=/root/.config/restic/password RESTIC_CACHE_DIR="$cache_dir" \
  restic snapshots --no-lock --repo "$REPO" --host "$hostname" --compact | tail -12
REMOTE
