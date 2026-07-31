#!/usr/bin/env bash
set -euo pipefail

: "${APP_NAME:?APP_NAME is required}"
: "${PROGRESS_FILE:?PROGRESS_FILE is required}"
: "${STATUS_FILE:?STATUS_FILE is required}"
: "${LOG_FILE:?LOG_FILE is required}"

PROGRESS_INTERVAL_SECONDS="${PROGRESS_INTERVAL_SECONDS:-30}"
RESTIC_REPO_REDACT="${RESTIC_REPO_REDACT:-}"
last_emitted=-1

log() {
  printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" | tee -a "$LOG_FILE"
}

atomic_write() {
  local destination="$1"
  local payload="$2"
  local temporary="${destination}.tmp.$$"
  printf '%s\n' "$payload" >"$temporary"
  chmod 0600 "$temporary"
  mv -f "$temporary" "$destination"
}

while IFS= read -r line || [[ -n "$line" ]]; do
  if ! jq -e 'type == "object"' >/dev/null 2>&1 <<<"$line"; then
    log '[WARN] Restic emitted a non-JSON diagnostic; content suppressed'
    continue
  fi

  message_type="$(jq -r '.message_type // "unknown"' <<<"$line")"
  case "$message_type" in
    status)
      now="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
      normalized="$(jq -c \
        --arg app "$APP_NAME" \
        --arg updated_at "$now" \
        '{
          state: "running",
          app: $app,
          updated_at: $updated_at,
          phase: (if ((.total_files // 0) == 0 and (.total_bytes // 0) == 0) then "scanning" else "backing_up" end),
          seconds_elapsed: (.seconds_elapsed // 0),
          seconds_remaining: (.seconds_remaining // null),
          percent_done: (.percent_done // null),
          files_done: (.files_done // 0),
          total_files: (.total_files // 0),
          bytes_done: (.bytes_done // 0),
          total_bytes: (.total_bytes // 0),
          error_count: (.error_count // 0)
        }' <<<"$line")"
      atomic_write "$PROGRESS_FILE" "$normalized"

      elapsed="$(jq -r '.seconds_elapsed // 0 | floor' <<<"$line")"
      if (( last_emitted < 0 || elapsed - last_emitted >= PROGRESS_INTERVAL_SECONDS )); then
        percent="$(jq -r 'if .percent_done == null then "n/a" else ((.percent_done * 1000 | floor) / 10 | tostring) + "%" end' <<<"$line")"
        files="$(jq -r '"\(.files_done // 0)/\(.total_files // 0) files"' <<<"$line")"
        bytes="$(jq -r '"\(.bytes_done // 0)/\(.total_bytes // 0) bytes"' <<<"$line")"
        phase="$(jq -r '.phase' <<<"$normalized")"
        log "[PROGRESS] phase=${phase} percent=${percent} ${files} ${bytes} elapsed=${elapsed}s"
        last_emitted="$elapsed"
      fi
      ;;
    summary)
      now="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
      normalized="$(jq -c \
        --arg app "$APP_NAME" \
        --arg completed_at "$now" \
        '{
          state: "completed",
          app: $app,
          completed_at: $completed_at,
          snapshot_id: (.snapshot_id // null),
          files_new: (.files_new // 0),
          files_changed: (.files_changed // 0),
          files_unmodified: (.files_unmodified // 0),
          data_added: (.data_added // 0),
          data_added_packed: (.data_added_packed // null),
          total_files_processed: (.total_files_processed // 0),
          total_bytes_processed: (.total_bytes_processed // 0),
          total_duration: (.total_duration // 0),
          backup_start: (.backup_start // null),
          backup_end: (.backup_end // null)
        }' <<<"$line")"
      atomic_write "$PROGRESS_FILE" "$normalized"
      atomic_write "$STATUS_FILE" "$normalized"
      snapshot="$(jq -r '.snapshot_id // "unavailable"' <<<"$normalized")"
      files="$(jq -r '.total_files_processed' <<<"$normalized")"
      bytes="$(jq -r '.total_bytes_processed' <<<"$normalized")"
      duration="$(jq -r '.total_duration' <<<"$normalized")"
      log "[SUMMARY] snapshot=${snapshot} files=${files} bytes=${bytes} duration=${duration}s"
      ;;
    error)
      message="$(jq -r '.error.message // .message // .during // "Restic reported an error"' <<<"$line")"
      if [[ -n "$RESTIC_REPO_REDACT" ]]; then message="${message//"$RESTIC_REPO_REDACT"/[repository]}"; fi
      log "[ERROR] ${message}"
      ;;
    verbose_status)
      # Deliberately ignored: per-file paths are noisy and can disclose application data.
      ;;
    *)
      log "[INFO] Ignoring Restic JSON message type: ${message_type}"
      ;;
  esac
done
