#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF' >&2
Usage:
  gitea-restic-lock-guard.sh diagnose
  gitea-restic-lock-guard.sh apply <full-lock-id> <UNLOCK-GITEA-full-lock-id>
EOF
}

MODE="${1:-diagnose}"
EXPECTED_ID="${2:-}"
CONFIRMATION="${3:-}"
case "$MODE" in diagnose|apply) ;; *) usage; exit 2 ;; esac
if [[ "$MODE" == apply ]]; then
  [[ "$EXPECTED_ID" =~ ^[0-9a-f]{64}$ ]] || { echo 'apply requires one full 64-character lock ID' >&2; exit 2; }
  [[ "$CONFIRMATION" == "UNLOCK-GITEA-$EXPECTED_ID" ]] || { echo "apply requires exact confirmation: UNLOCK-GITEA-$EXPECTED_ID" >&2; exit 2; }
fi

ssh -o BatchMode=yes -o ConnectTimeout=10 dandelion sudo /run/current-system/sw/bin/bash -s -- "$MODE" "${EXPECTED_ID:-none}" <<'REMOTE'
set -euo pipefail
mode="$1"
expected_id="$2"
export RESTIC_REPOSITORY='rclone:gdrive:gitea-restic'
export RESTIC_PASSWORD_FILE='/run/secrets/gitea_restic/password'
export RCLONE_CONFIG='/run/gitea-restic/rclone.conf'
export RESTIC_CACHE_DIR='/var/cache/gitea-restic'

systemctl is-active --quiet gitea-restic-rclone-config.service
mapfile -t locks < <(restic list locks --no-lock | awk 'NF {print $1}')
printf 'lock_count=%s\n' "${#locks[@]}"
printf 'lock_ids=%s\n' "$(IFS=,; echo "${locks[*]:-none}")"

latest_snapshot() {
  restic snapshots --json --latest 1 --tag gitea-coherent |
    jq -r 'if length == 0 then "latest_snapshot=none" else max_by(.time) | "latest_snapshot_time=" + .time + "\nlatest_snapshot_id=" + .short_id end'
}
latest_snapshot

if [[ "$mode" == diagnose ]]; then
  for id in "${locks[@]}"; do
    restic cat lock "$id" --no-lock |
      jq -r --arg id "$id" '"lock=" + $id + " time=" + .time + " host=" + .hostname + " pid=" + (.pid|tostring) + " exclusive=" + (.exclusive|tostring)'
  done
  exit 0
fi

[[ ${#locks[@]} -eq 1 && "${locks[0]}" == "$expected_id" ]] || {
  echo 'lock set changed since approval; refusing unlock' >&2
  exit 1
}
for process in restic rclone; do
  if pgrep -x "$process" >/dev/null; then
    echo "$process is active; refusing unlock" >&2
    exit 1
  fi
done
for unit in gitea-restic-backup.service gitea-restic-prune.service; do
  [[ "$(systemctl is-active "$unit" || true)" != active ]] || { echo "$unit is active; refusing unlock" >&2; exit 1; }
done
lock_json="$(restic cat lock "$expected_id" --no-lock)"
lock_host="$(jq -r '.hostname' <<<"$lock_json")"
lock_pid="$(jq -r '.pid' <<<"$lock_json")"
lock_epoch="$(date -d "$(jq -r '.time' <<<"$lock_json")" +%s)"
age=$(( $(date +%s) - lock_epoch ))
[[ "$lock_host" == dandelion ]] || { echo 'lock belongs to another host; refusing unlock' >&2; exit 1; }
if kill -0 "$lock_pid" 2>/dev/null; then echo 'lock PID is still active; refusing unlock' >&2; exit 1; fi
(( age > 3600 )) || { echo 'lock is too recent; refusing unlock' >&2; exit 1; }

restic unlock
mapfile -t remaining < <(restic list locks --no-lock | awk 'NF {print $1}')
[[ ${#remaining[@]} -eq 0 ]] || { echo 'repository still has locks after guarded unlock' >&2; exit 1; }
echo "removed_lock=$expected_id"

systemctl reset-failed gitea-restic-check.service
systemctl start gitea-restic-check.service
[[ "$(systemctl show gitea-restic-check.service -p Result --value)" == success ]]
echo 'check_result=success'
latest_snapshot
REMOTE
