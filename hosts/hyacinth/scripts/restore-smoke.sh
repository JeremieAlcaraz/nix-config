#!/usr/bin/env bash
set -euo pipefail

RESTIC_REPOSITORY="${HYACINTH_RESTIC_REPOSITORY:-rclone:gdrive_backup:hermes-hyacinth-runtime}"
RESTIC_PASSWORD_FILE="${HYACINTH_RESTIC_PASSWORD_FILE:-~/code/agents/harness/hermes-runtime/.restic-password}"
RESTORE_DIR="${HYACINTH_RESTORE_SMOKE_DIR:-}"
KEEP_RESTORE="${HYACINTH_RESTORE_SMOKE_KEEP:-0}"

log() { printf '[hyacinth-restore-smoke] %s\n' "$*"; }
fail() { printf '[hyacinth-restore-smoke] ERROR: %s\n' "$*" >&2; exit 1; }

command -v restic >/dev/null || fail "restic is required"
[[ -f "$RESTIC_PASSWORD_FILE" ]] || fail "missing Restic password file: $RESTIC_PASSWORD_FILE"

export RESTIC_REPOSITORY
export RESTIC_PASSWORD_FILE

if [[ -z "$RESTORE_DIR" ]]; then
  RESTORE_DIR="$(mktemp -d)"
fi
cleanup() {
  if [[ "$KEEP_RESTORE" != "1" && -n "$RESTORE_DIR" ]]; then
    rm -rf "$RESTORE_DIR"
  fi
}
trap cleanup EXIT

log "restoring latest hyacinth runtime snapshot to $RESTORE_DIR"
restic restore latest \
  --tag hermes --tag hyacinth --tag runtime \
  --target "$RESTORE_DIR"

find_one() {
  local pattern="$1"
  find "$RESTORE_DIR" -path "$pattern" -type f | head -1
}

STATE_DB="$(find_one '*/state.db')"
USER_MD="$(find_one '*/memories/USER.md')"
SESSIONS_JSON="$(find_one '*/sessions/sessions.json')"
AUTH_JSON="$(find_one '*/auth.json')"
ENV_FILE="$(find_one '*/.env')"

[[ -n "$STATE_DB" ]] || fail "restored state.db not found"
[[ -n "$USER_MD" ]] || fail "restored memories/USER.md not found"
[[ -n "$SESSIONS_JSON" ]] || fail "restored sessions/sessions.json not found"
[[ -n "$AUTH_JSON" ]] || fail "restored auth.json not found"
[[ -n "$ENV_FILE" ]] || fail "restored .env not found"

if command -v sqlite3 >/dev/null; then
  log "checking restored SQLite integrity"
  sqlite3 "$STATE_DB" 'PRAGMA integrity_check;' | grep -qx 'ok'
fi

log "restore smoke OK"
log "state_db=$STATE_DB"
log "user_memory=$USER_MD"
log "sessions=$SESSIONS_JSON"
if [[ "$KEEP_RESTORE" = "1" ]]; then
  log "kept restore dir: $RESTORE_DIR"
fi
