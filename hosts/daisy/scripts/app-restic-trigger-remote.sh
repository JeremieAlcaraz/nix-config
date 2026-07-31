#!/usr/bin/env bash
set -euo pipefail

usage() {
  echo 'Usage: app-restic-trigger-remote.sh <app> [max-wait-seconds] [poll-seconds]' >&2
}

APP="${1:-}"
MAX_WAIT_SECONDS="${2:-1800}"
POLL_SECONDS="${3:-5}"

[[ "$APP" =~ ^[a-z][a-z0-9-]*$ ]] || { usage; exit 2; }
[[ "$MAX_WAIT_SECONDS" =~ ^[0-9]+$ ]] || { echo 'max wait must be a non-negative integer' >&2; exit 2; }
[[ "$POLL_SECONDS" =~ ^[0-9]+([.][0-9]+)?$ ]] || { echo 'poll interval must be numeric' >&2; exit 2; }

SERVICE="${APP}-restic-backup.service"
STATUS_ROOT="${RESTIC_STATUS_ROOT:-/var/lib}"
STATUS_FILE="${STATUS_ROOT}/${APP}-restic-backup/status.json"
PROGRESS_FILE="${STATUS_ROOT}/${APP}-restic-backup/progress.json"
started_at="$(date +%s)"
followed_existing=false
launched_new=false

active_state() {
  systemctl show "$SERVICE" -p ActiveState --value 2>/dev/null || echo unknown
}

state="$(active_state)"
case "$state" in
  active|activating|reloading)
    followed_existing=true
    ;;
  *)
    systemctl reset-failed "$SERVICE" >/dev/null 2>&1 || true
    systemctl start --no-block "$SERVICE"
    launched_new=true
    ;;
esac

while true; do
  state="$(active_state)"
  now="$(date +%s)"
  elapsed=$((now - started_at))

  case "$state" in
    active|activating|reloading)
      if [[ -s "$PROGRESS_FILE" ]] && jq -e . "$PROGRESS_FILE" >/dev/null 2>&1; then
        jq -r '"[backup] state=\(.state // "running") phase=\(.phase // "unknown") percent=" + (if .percent_done == null then "n/a" else (((.percent_done * 1000 | floor) / 10) | tostring) + "%" end) + " files=\(.files_done // 0)/\(.total_files // 0) bytes=\(.bytes_done // 0)/\(.total_bytes // 0)"' "$PROGRESS_FILE" >&2
      else
        echo "[backup] state=${state}; progress not available yet" >&2
      fi
      if (( elapsed >= MAX_WAIT_SECONDS )); then
        jq -nc \
          --arg state timed_out_but_running \
          --arg service "$SERVICE" \
          --argjson followed_existing "$followed_existing" \
          --argjson waited_seconds "$elapsed" \
          '{state:$state,service:$service,followed_existing:$followed_existing,waited_seconds:$waited_seconds,backup_continues:true}'
        exit 0
      fi
      sleep "$POLL_SECONDS"
      ;;
    *)
      result="$(systemctl show "$SERVICE" -p Result --value 2>/dev/null || echo unknown)"
      status_mtime=0
      [[ ! -e "$STATUS_FILE" ]] || status_mtime="$(stat -c %Y "$STATUS_FILE")"
      if [[ "$launched_new" == true && "$status_mtime" -lt "$started_at" && "$elapsed" -lt "$MAX_WAIT_SECONDS" ]]; then
        sleep "$POLL_SECONDS"
        continue
      fi
      if [[ "$result" == success && -s "$STATUS_FILE" ]] && jq -e '.state == "completed"' "$STATUS_FILE" >/dev/null 2>&1; then
        jq -c \
          --arg service "$SERVICE" \
          --argjson followed_existing "$followed_existing" \
          --argjson waited_seconds "$elapsed" \
          '. + {service:$service,followed_existing:$followed_existing,waited_seconds:$waited_seconds,backup_continues:false}' \
          "$STATUS_FILE"
        exit 0
      fi

      if [[ -s "$STATUS_FILE" ]] && jq -e '.state == "snapshot_succeeded_prune_failed"' "$STATUS_FILE" >/dev/null 2>&1; then
        jq -c \
          --arg service "$SERVICE" \
          --arg result "$result" \
          --argjson followed_existing "$followed_existing" \
          --argjson waited_seconds "$elapsed" \
          '. + {service:$service,systemd_result:$result,followed_existing:$followed_existing,waited_seconds:$waited_seconds,backup_continues:false}' \
          "$STATUS_FILE"
      elif [[ -s "$STATUS_FILE" ]] && jq -e . "$STATUS_FILE" >/dev/null 2>&1; then
        jq -c \
          --arg service "$SERVICE" \
          --arg result "$result" \
          --argjson followed_existing "$followed_existing" \
          --argjson waited_seconds "$elapsed" \
          '. + {state:"failed",service:$service,systemd_result:$result,followed_existing:$followed_existing,waited_seconds:$waited_seconds,backup_continues:false}' \
          "$STATUS_FILE"
      else
        jq -nc \
          --arg state failed \
          --arg service "$SERVICE" \
          --arg result "$result" \
          --argjson followed_existing "$followed_existing" \
          --argjson waited_seconds "$elapsed" \
          '{state:$state,service:$service,systemd_result:$result,followed_existing:$followed_existing,waited_seconds:$waited_seconds,backup_continues:false}'
      fi
      exit 1
      ;;
  esac
done
