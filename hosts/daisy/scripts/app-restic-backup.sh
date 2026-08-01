#!/usr/bin/env bash
set -euo pipefail

: "${APP_NAME:?APP_NAME is required}"
: "${RESTIC_REPO:?RESTIC_REPO is required}"
: "${RESTIC_SOURCE:?RESTIC_SOURCE is required}"

RESTIC_PASSWORD_FILE="${RESTIC_PASSWORD_FILE:-/root/.config/restic/password}"
RESTIC_HOST="${RESTIC_HOST:-$(hostname -s)}"
RESTIC_TAGS="${RESTIC_TAGS:-${APP_NAME}}"
KEEP_DAILY="${KEEP_DAILY:-7}"
LOG_FILE="${LOG_FILE:-/var/log/${APP_NAME}-restic-backup.log}"
EXCLUDES_FILE="${EXCLUDES_FILE:-}"
HOME="${HOME:-/root}"
XDG_CACHE_HOME="${XDG_CACHE_HOME:-${HOME}/.cache}"
RESTIC_CACHE_DIR="${RESTIC_CACHE_DIR:-${XDG_CACHE_HOME}/restic}"
STATE_DIR="${STATE_DIR:-/var/lib/${APP_NAME}-restic-backup}"
PROGRESS_FILE="${PROGRESS_FILE:-${STATE_DIR}/progress.json}"
STATUS_FILE="${STATUS_FILE:-${STATE_DIR}/status.json}"
LOCK_STATUS_FILE="${LOCK_STATUS_FILE:-${STATE_DIR}/locks.json}"
PROGRESS_PARSER="${PROGRESS_PARSER:-/opt/daisy-apps/_shared/restic-json-progress.sh}"
LOCK_DIAGNOSTIC="${LOCK_DIAGNOSTIC:-/opt/daisy-apps/_shared/restic-lock-diagnostics.sh}"
PROGRESS_INTERVAL_SECONDS="${PROGRESS_INTERVAL_SECONDS:-30}"
RESTIC_PROGRESS_FPS="${RESTIC_PROGRESS_FPS:-0.1}"

export HOME XDG_CACHE_HOME RESTIC_CACHE_DIR RESTIC_PROGRESS_FPS
prune_output=""
lock_temporary=""
cleanup_temporary_files() {
  [[ -z "$prune_output" ]] || rm -f "$prune_output"
  [[ -z "$lock_temporary" ]] || rm -f "$lock_temporary"
}
trap cleanup_temporary_files EXIT

log() {
  echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "$LOG_FILE"
}

atomic_status() {
  local payload="$1"
  local temporary="${STATUS_FILE}.tmp.$$"
  printf '%s\n' "$payload" >"$temporary"
  chmod 0600 "$temporary"
  mv -f "$temporary" "$STATUS_FILE"
  cp "$STATUS_FILE" "${PROGRESS_FILE}.tmp.$$"
  chmod 0600 "${PROGRESS_FILE}.tmp.$$"
  mv -f "${PROGRESS_FILE}.tmp.$$" "$PROGRESS_FILE"
}

atomic_lock_status() {
  local payload="$1"
  local temporary="${LOCK_STATUS_FILE}.tmp.$$"
  printf '%s\n' "$payload" >"$temporary"
  chmod 0600 "$temporary"
  mv -f "$temporary" "$LOCK_STATUS_FILE"
}

install -d -o root -g root -m 0700 "$RESTIC_CACHE_DIR" "$STATE_DIR"

if [[ ! -f "$RESTIC_PASSWORD_FILE" ]]; then
  log "[ERROR] Missing restic password file: $RESTIC_PASSWORD_FILE"
  exit 1
fi
if [[ ! -d "$RESTIC_SOURCE" ]]; then
  log "[ERROR] Source path not found: $RESTIC_SOURCE"
  exit 1
fi
if [[ ! -x "$PROGRESS_PARSER" ]]; then
  log "[ERROR] Missing Restic progress parser"
  exit 1
fi
if ! command -v jq >/dev/null 2>&1; then
  log "[ERROR] jq is required for Restic progress parsing"
  exit 1
fi

started_at="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
initial="$(jq -nc --arg app "$APP_NAME" --arg started_at "$started_at" '{state:"running",app:$app,phase:"starting",started_at:$started_at,percent_done:null,files_done:0,total_files:0,bytes_done:0,total_bytes:0,error_count:0}')"
atomic_status "$initial"

backup_args=(backup "$RESTIC_SOURCE" --repo "$RESTIC_REPO" --host "$RESTIC_HOST" --json)
for tag in $RESTIC_TAGS; do backup_args+=(--tag "$tag"); done
if [[ -n "$EXCLUDES_FILE" && -f "$EXCLUDES_FILE" ]]; then backup_args+=(--exclude-file "$EXCLUDES_FILE"); fi

log "=== ${APP_NAME} restic backup started ==="
log "Source: ${RESTIC_SOURCE}"
log "Repository: configured (value suppressed)"
log "Host: ${RESTIC_HOST}"
log "Tags: ${RESTIC_TAGS}"
log "Cache: ${RESTIC_CACHE_DIR}"

if RESTIC_PASSWORD_FILE="$RESTIC_PASSWORD_FILE" restic "${backup_args[@]}" 2>&1 | \
  env APP_NAME="$APP_NAME" \
    PROGRESS_FILE="$PROGRESS_FILE" \
    STATUS_FILE="$STATUS_FILE" \
    LOG_FILE="$LOG_FILE" \
    PROGRESS_INTERVAL_SECONDS="$PROGRESS_INTERVAL_SECONDS" \
    RESTIC_REPO_REDACT="$RESTIC_REPO" \
    "$PROGRESS_PARSER"; then
  log "[OK] Backup complete"
else
  rc=$?
  finished_at="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
  failed="$(jq -nc --arg app "$APP_NAME" --arg started_at "$started_at" --arg finished_at "$finished_at" --argjson exit_code "$rc" '{state:"failed",app:$app,started_at:$started_at,finished_at:$finished_at,exit_code:$exit_code}')"
  atomic_status "$failed"
  log "[ERROR] Backup failed with exit code $rc"
  exit "$rc"
fi

prune_state=skipped
if [[ "${RESTIC_FORGET:-1}" == 1 ]]; then
  if [[ -s "$STATUS_FILE" ]] && jq -e . "$STATUS_FILE" >/dev/null 2>&1; then
    temporary="${PROGRESS_FILE}.tmp.$$"
    jq -c '. + {state:"running",phase:"pruning"}' "$STATUS_FILE" >"$temporary"
    chmod 0600 "$temporary"
    mv -f "$temporary" "$PROGRESS_FILE"
  fi
  prune_output="${STATE_DIR}/prune-output.tmp.$$"
  : >"$prune_output"
  chmod 0600 "$prune_output"
  if RESTIC_PASSWORD_FILE="$RESTIC_PASSWORD_FILE" restic forget \
    --repo "$RESTIC_REPO" \
    --host "$RESTIC_HOST" \
    --keep-daily "$KEEP_DAILY" \
    --prune \
    >"$prune_output" 2>&1; then
    prune_state=completed
    lock_status="$(jq -nc --arg app "$APP_NAME" --arg generated_at "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" '{app:$app,generated_at:$generated_at,source:"successful_prune",any_backup_process_running:false,lock_count:0,locks:[]}')"
    atomic_lock_status "$lock_status"
    log "[OK] Prune complete"
  else
    prune_state=failed
    log "[ERROR] Snapshot succeeded but prune failed; diagnostic details retained without repository credentials"
    if [[ -x "$LOCK_DIAGNOSTIC" ]]; then
      lock_temporary="${LOCK_STATUS_FILE}.tmp.$$"
      if RESTIC_PASSWORD_FILE="$RESTIC_PASSWORD_FILE" RESTIC_CACHE_DIR="$RESTIC_CACHE_DIR" \
        "$LOCK_DIAGNOSTIC" "$APP_NAME" "$RESTIC_REPO" diagnose >"$lock_temporary"; then
        chmod 0600 "$lock_temporary"
        mv -f "$lock_temporary" "$LOCK_STATUS_FILE"
      else
        rm -f "$lock_temporary"
        log "[WARN] Restic lock diagnostics failed"
      fi
    fi
  fi
  rm -f "$prune_output"
fi

final_state=completed
[[ "$prune_state" != failed ]] || final_state=snapshot_succeeded_prune_failed
if [[ -s "$STATUS_FILE" ]] && jq -e . "$STATUS_FILE" >/dev/null 2>&1; then
  temporary="${STATUS_FILE}.tmp.$$"
  jq -c --arg prune_state "$prune_state" --arg state "$final_state" '. + {state:$state,prune_state:$prune_state}' "$STATUS_FILE" >"$temporary"
  chmod 0600 "$temporary"
  mv -f "$temporary" "$STATUS_FILE"
  cp "$STATUS_FILE" "${PROGRESS_FILE}.tmp.$$"
  chmod 0600 "${PROGRESS_FILE}.tmp.$$"
  mv -f "${PROGRESS_FILE}.tmp.$$" "$PROGRESS_FILE"
fi

if [[ "$prune_state" == failed ]]; then
  log "=== ${APP_NAME} restic snapshot done; prune failed ==="
  exit 4
fi

log "=== ${APP_NAME} restic backup done ==="
