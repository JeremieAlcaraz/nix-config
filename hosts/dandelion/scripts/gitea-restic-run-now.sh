#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-}"
case "$MODE" in
  status) ;;
  RUN-GITEA-BACKUP-NOW) ;;
  *) echo 'Usage: gitea-restic-run-now.sh status|RUN-GITEA-BACKUP-NOW' >&2; exit 2 ;;
esac

ssh -o BatchMode=yes -o ConnectTimeout=10 dandelion sudo /run/current-system/sw/bin/bash -s -- "$MODE" <<'REMOTE'
set -euo pipefail
mode="$1"
unit=gitea-restic-backup.service
if [[ "$mode" == status ]]; then
  systemctl show "$unit" -p ActiveState -p SubState -p Result -p ExecMainStatus -p ExecMainStartTimestamp -p ExecMainExitTimestamp -p InvocationID
  journalctl -u "$unit" -n 80 --no-pager -o short-iso-precise |
    sed -E 's#rclone:[^[:space:]]+#<repository>#g; s#gdrive[^[:space:]]*#<repository>#g'
  exit 0
fi
for process in restic rclone; do
  if pgrep -x "$process" >/dev/null; then
    echo "$process is already active; refusing a duplicate backup" >&2
    exit 1
  fi
done
if [[ "$(systemctl is-active "$unit" || true)" == active ]]; then
  echo 'Gitea backup is already running; refusing a duplicate invocation' >&2
  exit 1
fi
before="$(date +%s)"
systemctl reset-failed "$unit"
systemctl start "$unit"
[[ "$(systemctl show "$unit" -p Result --value)" == success ]]
export RESTIC_REPOSITORY='rclone:gdrive:gitea-restic'
export RESTIC_PASSWORD_FILE='/run/secrets/gitea_restic/password'
export RCLONE_CONFIG='/run/gitea-restic/rclone.conf'
export RESTIC_CACHE_DIR='/var/cache/gitea-restic'
latest="$(restic snapshots --json --latest 1 --tag gitea-coherent)"
latest_row="$(jq -c 'max_by(.time)' <<<"$latest")"
latest_epoch="$(date -d "$(jq -r '.time' <<<"$latest_row")" +%s)"
(( latest_epoch >= before )) || { echo 'service succeeded but no new coherent snapshot was found' >&2; exit 1; }
jq -r '"snapshot_time=" + .time + "\nsnapshot_id=" + .short_id' <<<"$latest_row"
echo 'backup_result=success'
REMOTE
