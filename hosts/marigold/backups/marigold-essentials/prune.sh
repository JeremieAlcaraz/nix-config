#!/usr/bin/env bash
set -euo pipefail

# ─────────────────────────────────────────────
# prune.sh — Restic snapshot retention cleanup
# Usage: ./prune.sh
# ─────────────────────────────────────────────

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$SCRIPT_DIR"

# ── Config ────────────────────────────────────
REPO="${RESTIC_REPOSITORY:-rclone:gdrive_backup:marigold-essentials}"
LOG_DIR="${BACKUP_LOG_DIR:-$HOME/.local/log/backup-marigold-essentials}"
LOG_FILE="$LOG_DIR/prune-$(date +%Y-%m-%d).log"

# Politique de rétention
KEEP_DAILY="${PRUNE_KEEP_DAILY:-7}"
KEEP_WEEKLY="${PRUNE_KEEP_WEEKLY:-4}"
KEEP_MONTHLY="${PRUNE_KEEP_MONTHLY:-12}"

# ── Helpers ───────────────────────────────────
log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "$LOG_FILE"; }
die() { log "ERROR: $*"; exit 1; }

# ── Checks ────────────────────────────────────
check_deps() {
  command -v restic >/dev/null 2>&1 || die "restic not found — brew install restic"
}

check_env() {
  [[ -n "${RESTIC_PASSWORD:-}" ]] || die "RESTIC_PASSWORD is not set"
}

# ── Prune ─────────────────────────────────────
run_prune() {
  log "Pruning snapshots..."
  log "Policy: keep-daily=$KEEP_DAILY keep-weekly=$KEEP_WEEKLY keep-monthly=$KEEP_MONTHLY"

  restic -r "$REPO" forget \
    --keep-daily  "$KEEP_DAILY" \
    --keep-weekly "$KEEP_WEEKLY" \
    --keep-monthly "$KEEP_MONTHLY" \
    --prune \
    2>&1 | tee -a "$LOG_FILE"

  log "Prune complete."
}

# ── Main ──────────────────────────────────────
main() {
  mkdir -p "$LOG_DIR"

  log "════════════════════════════════════════"
  log "prune-marigold-essentials started"

  check_deps
  check_env
  run_prune

  log "prune-marigold-essentials finished"
  log "════════════════════════════════════════"
}

main "$@"
