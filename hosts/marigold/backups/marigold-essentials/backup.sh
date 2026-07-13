#!/usr/bin/env bash
set -euo pipefail

# ─────────────────────────────────────────────
# backup.sh — Restic backup of marigold essentials to Google Drive
# Usage: ./backup.sh [--prune]
# ─────────────────────────────────────────────

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$SCRIPT_DIR"

# ── Config ────────────────────────────────────
SOURCE="${BACKUP_SOURCE:-$HOME/c}"
SOURCE_LIST="${BACKUP_SOURCES:-$SOURCE:$HOME/tries:$HOME/Documents/branding}"
REPO="${RESTIC_REPOSITORY:-rclone:gdrive_backup:marigold-essentials}"
IGNORE_FILE="${BACKUP_IGNORE_FILE:-$PROJECT_DIR/.restic-ignore}"
TAG="${BACKUP_TAG:-marigold-essentials}"
LOG_DIR="${BACKUP_LOG_DIR:-$HOME/.local/log/backup-marigold-essentials}"
LOG_FILE="$LOG_DIR/backup-$(date +%Y-%m-%d).log"
MAX_RETRIES="${BACKUP_MAX_RETRIES:-3}"
RETRY_SLEEP_SECONDS="${BACKUP_RETRY_SLEEP_SECONDS:-45}"
IFS=':' read -r -a SOURCES <<< "$SOURCE_LIST"

# ── Args ──────────────────────────────────────
DO_PRUNE=false
for arg in "$@"; do
  case "$arg" in
    --prune) DO_PRUNE=true ;;
    *) echo "Unknown argument: $arg" >&2; exit 1 ;;
  esac
done

# ── Helpers ───────────────────────────────────
log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "$LOG_FILE"; }
die() { log "ERROR: $*"; notify "Backup ✗" "$*"; exit 1; }

notify() {
  local title="$1" msg="$2"
  # macOS native notification (no extra dep)
  osascript -e "display notification \"$msg\" with title \"$title\"" 2>/dev/null || true
}

# ── Checks ────────────────────────────────────
check_deps() {
  command -v restic >/dev/null 2>&1 || die "restic not found — brew install restic"
  command -v rclone >/dev/null 2>&1 || die "rclone not found — brew install rclone"
}

check_env() {
  # Supporte RESTIC_PASSWORD_FILE (launchd) ou RESTIC_PASSWORD (direct)
  if [[ -n "${RESTIC_PASSWORD_FILE:-}" ]]; then
    [[ -f "$RESTIC_PASSWORD_FILE" ]] || die "RESTIC_PASSWORD_FILE not found: $RESTIC_PASSWORD_FILE"
    export RESTIC_PASSWORD
    RESTIC_PASSWORD="$(cat "$RESTIC_PASSWORD_FILE")"
  fi
  [[ -n "${RESTIC_PASSWORD:-}" ]] || die "RESTIC_PASSWORD is not set (source .env or export it)"
  [[ -f "$IGNORE_FILE" ]] || die "Ignore file not found: $IGNORE_FILE"
  for source_dir in "${SOURCES[@]}"; do
    [[ -d "$source_dir" ]] || die "Source directory not found: $source_dir"
  done
}

# ── Backup ────────────────────────────────────
run_backup() {
  local attempt=1

  log "Starting backup: ${SOURCES[*]} → $REPO"
  log "Ignore file: $IGNORE_FILE"

  while (( attempt <= MAX_RETRIES )); do
    local attempt_log
    attempt_log="$(mktemp)"

    log "Backup attempt ${attempt}/${MAX_RETRIES}..."

    set +e
    restic -r "$REPO" backup "${SOURCES[@]}" \
      --exclude-file "$IGNORE_FILE" \
      --tag "$TAG" \
      --verbose \
      2>&1 | tee -a "$LOG_FILE" "$attempt_log"
    local status=${PIPESTATUS[0]}
    set -e

    if [[ $status -eq 0 ]]; then
      rm -f "$attempt_log"
      log "Backup complete."
      notify "Backup ✓" "$(date '+%H:%M') — marigold essentials sauvegardé"
      return 0
    fi

    # Si lock détecté, on tente de supprimer les locks stale.
    if /usr/bin/grep -qiE "repository is already locked|unable to create lock" "$attempt_log"; then
      log "Lock détecté: tentative de 'restic unlock'..."
      set +e
      restic -r "$REPO" unlock 2>&1 | tee -a "$LOG_FILE"
      set -e
    fi

    rm -f "$attempt_log"

    if (( attempt < MAX_RETRIES )); then
      log "Backup attempt ${attempt} failed (exit=$status). Retry dans ${RETRY_SLEEP_SECONDS}s..."
      sleep "$RETRY_SLEEP_SECONDS"
    else
      die "Backup failed after ${MAX_RETRIES} attempts (last exit=$status)."
    fi

    attempt=$((attempt + 1))
  done
}

# ── Prune ─────────────────────────────────────
run_prune() {
  log "Pruning old snapshots..."

  restic -r "$REPO" forget \
    --keep-daily 7 \
    --keep-weekly 4 \
    --keep-monthly 12 \
    --prune \
    2>&1 | tee -a "$LOG_FILE"

  log "Prune complete."
}

# ── Main ──────────────────────────────────────
main() {
  mkdir -p "$LOG_DIR"

  log "════════════════════════════════════════"
  log "backup-marigold-essentials started"

  check_deps
  check_env
  run_backup

  if [[ "$DO_PRUNE" == true ]]; then
    run_prune
  fi

  log "backup-marigold-essentials finished"
  log "════════════════════════════════════════"
}

main "$@"
