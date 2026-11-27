#!/usr/bin/env bash
set -euo pipefail

# ─────────────────────────────────────────────
# install-launchd.sh — Install/uninstall launchd backup job
# Usage:
#   ./install-launchd.sh install
#   ./install-launchd.sh uninstall
# ─────────────────────────────────────────────

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$SCRIPT_DIR"

PLIST_SRC="$PROJECT_DIR/com.jeremie.backup-marigold-essentials.plist"
PLIST_LABEL="com.jeremie.backup-marigold-essentials"
PLIST_DEST="$HOME/Library/LaunchAgents/$PLIST_LABEL.plist"
LEGACY_PLIST_LABEL="com.jeremie.backup-dev"
LEGACY_PLIST_DEST="$HOME/Library/LaunchAgents/$LEGACY_PLIST_LABEL.plist"
ENV_FILE="$PROJECT_DIR/.env"
PASSWORD_FILE="$PROJECT_DIR/.env.password"
LOG_DIR="$HOME/.local/log/backup-marigold-essentials"

log() { echo "  $*"; }
die() { echo "ERROR: $*" >&2; exit 1; }

is_loaded() {
  local label="$1"
  launchctl list "$label" &>/dev/null
}

unload_agent() {
  local label="$1" plist="$2"

  if is_loaded "$label"; then
    if [[ -f "$plist" ]]; then
      launchctl unload "$plist" 2>/dev/null || launchctl remove "$label" 2>/dev/null || true
    else
      launchctl remove "$label" 2>/dev/null || true
    fi
    log "Agent unloaded: $label"
  fi

  return 0
}

remove_plist() {
  local plist="$1"

  if [[ -f "$plist" ]]; then
    rm "$plist"
    log "Plist removed: $plist"
  fi

  return 0
}

cleanup_legacy_agent() {
  unload_agent "$LEGACY_PLIST_LABEL" "$LEGACY_PLIST_DEST"
  remove_plist "$LEGACY_PLIST_DEST"
}

cmd_install() {
  python3 "$SCRIPT_DIR/../../services/todoux/manage.py" guard-legacy --label "$PLIST_LABEL"
  echo "→ Installing launchd agent..."

  # Nettoyer l'ancien agent avant d'installer le nouveau label, sinon deux jobs
  # planifiés peuvent coexister pendant le renommage.
  cleanup_legacy_agent
  unload_agent "$PLIST_LABEL" "$PLIST_DEST"

  # Extraire RESTIC_PASSWORD dans un fichier dédié (plus sécurisé que plist en clair)
  [[ -f "$ENV_FILE" ]] || die ".env not found — run from project root"
  grep -E '^RESTIC_PASSWORD=' "$ENV_FILE" | cut -d'=' -f2 > "$PASSWORD_FILE"
  chmod 600 "$PASSWORD_FILE"
  log "Password file created: $PASSWORD_FILE"

  # Créer le dossier de logs
  mkdir -p "$LOG_DIR"
  log "Log dir: $LOG_DIR"

  # Copier le plist
  cp "$PLIST_SRC" "$PLIST_DEST"
  log "Plist installed: $PLIST_DEST"

  # Charger l'agent
  launchctl load "$PLIST_DEST"
  log "Agent loaded."

  echo ""
  echo "✓ backup-marigold-essentials agent installed — backup lancé chaque jour à 14h00"
  echo "  Logs : $LOG_DIR/launchd.log"
  echo "  Voir  : launchctl list | grep backup-marigold-essentials"
}

cmd_uninstall() {
  echo "→ Uninstalling launchd agent..."

  unload_agent "$PLIST_LABEL" "$PLIST_DEST"
  cleanup_legacy_agent

  remove_plist "$PLIST_DEST"
  [[ -f "$PASSWORD_FILE" ]] && rm "$PASSWORD_FILE" && log "Password file removed."

  echo "✓ backup-marigold-essentials agent uninstalled."
}

cmd_status() {
  echo "→ Agent status:"
  launchctl list | grep -E 'backup-(dev|marigold-essentials)' || echo "  (not loaded)"
  echo ""
  echo "→ Installed plists:"
  ls -1 "$HOME/Library/LaunchAgents" 2>/dev/null | grep -E 'backup-(dev|marigold-essentials)' || echo "  (none)"
  echo ""
  echo "→ Last log:"
  tail -20 "$LOG_DIR/launchd.log" 2>/dev/null || echo "  (no log yet)"
}

# ── Main ──────────────────────────────────────
case "${1:-}" in
  install)   cmd_install ;;
  uninstall) cmd_uninstall ;;
  status)    cmd_status ;;
  *)
    echo "Usage: $0 {install|uninstall|status}"
    exit 1
    ;;
esac
