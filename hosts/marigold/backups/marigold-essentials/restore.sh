#!/usr/bin/env bash
set -euo pipefail

# ─────────────────────────────────────────────
# restore.sh — Restic restore helper
# Usage:
#   ./restore.sh pick                  # picker interactif gum
#   ./restore.sh file <path>           # restaurer un fichier
#   ./restore.sh project <name>        # restaurer un projet entier
#   ./restore.sh snapshot [snapshot-id] # restaurer un snapshot complet
#   ./restore.sh list                  # lister les snapshots
# ─────────────────────────────────────────────

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$SCRIPT_DIR"

# ── Config ────────────────────────────────────
REPO="${RESTIC_REPOSITORY:-rclone:gdrive_backup:marigold-essentials}"
SOURCE_BASE="${BACKUP_SOURCE:-~/c}"
RESTORE_BASE="${RESTORE_TARGET:-$HOME/restored}"

# ── Helpers ───────────────────────────────────
log()  { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*"; }
die()  { echo "ERROR: $*" >&2; exit 1; }
info() { echo "  $*"; }

check_env() {
  if [[ -n "${RESTIC_PASSWORD_FILE:-}" ]]; then
    export RESTIC_PASSWORD
    RESTIC_PASSWORD="$(cat "$RESTIC_PASSWORD_FILE")"
  fi
  [[ -n "${RESTIC_PASSWORD:-}" ]] || die "RESTIC_PASSWORD is not set (source .env)"
}

# ── Commandes ─────────────────────────────────

# Picker interactif gum — liste les projets du dernier snapshot
cmd_pick() {
  command -v gum >/dev/null 2>&1 || die "gum not found — brew install gum"

  # Récupérer la liste des dossiers de premier niveau dans le dernier snapshot
  local projects
  projects=$(restic -r "$REPO" ls latest "$SOURCE_BASE" --no-lock 2>/dev/null \
    | grep -E "^$SOURCE_BASE/[^/]+$" \
    | sed "s|$SOURCE_BASE/||" \
    | sort)

  [[ -n "$projects" ]] || die "Aucun projet trouvé dans le dernier snapshot"

  # Picker gum — avec option "tout restaurer" en tête
  local selected
  selected=$(printf '[ tout restaurer ]\n%s' "$projects" | gum choose --header "Quel projet restaurer ?")

  [[ -n "$selected" ]] || { echo "Annulé."; exit 0; }

  if [[ "$selected" == "[ tout restaurer ]" ]]; then
    cmd_snapshot "latest"
  else
    gum confirm "Restaurer '$selected' depuis le dernier snapshot ?" || { echo "Annulé."; exit 0; }
    cmd_project "$selected" "latest"
  fi
}

# Lister les snapshots disponibles
cmd_list() {
  log "Snapshots disponibles :"
  restic -r "$REPO" snapshots
}

# Restaurer un fichier spécifique
# Usage: restore.sh file Users/jeremiealcaraz/c/dotfiles/nvim/init.lua
cmd_file() {
  local path="${1:-}"
  [[ -n "$path" ]] || die "Usage: $0 file <chemin-relatif-depuis-/>"
  local snapshot="${2:-latest}"
  local target="$RESTORE_BASE/file-$(date +%Y%m%d-%H%M%S)"

  log "Restauration fichier : $path"
  log "Snapshot : $snapshot → $target"

  mkdir -p "$target"
  restic -r "$REPO" restore "$snapshot" \
    --include "/$path" \
    --target "$target"

  log "✓ Fichier restauré dans : $target/$path"
}

# Restaurer un projet entier (par nom de dossier)
# Usage: restore.sh project dotfiles
cmd_project() {
  local name="${1:-}"
  [[ -n "$name" ]] || die "Usage: $0 project <nom-du-dossier>"
  local snapshot="${2:-latest}"
  local target="$RESTORE_BASE/project-$name-$(date +%Y%m%d-%H%M%S)"

  log "Restauration projet : $name"
  log "Snapshot : $snapshot → $target"

  mkdir -p "$target"
  restic -r "$REPO" restore "$snapshot" \
    --include "$SOURCE_BASE/$name" \
    --target "$target"

  log "✓ Projet restauré dans : $target"
  info "Structure : $target$SOURCE_BASE/$name/"
}

# Restaurer un snapshot complet
# Usage: restore.sh snapshot [snapshot-id]
cmd_snapshot() {
  local snapshot="${1:-latest}"
  local target="$RESTORE_BASE/full-$(date +%Y%m%d-%H%M%S)"

  log "Restauration snapshot complet : $snapshot"
  log "Destination : $target"
  echo ""
  read -r -p "  ⚠️  Confirmer la restauration complète ? [y/N] " confirm
  [[ "$confirm" == "y" || "$confirm" == "Y" ]] || { echo "Annulé."; exit 0; }

  mkdir -p "$target"
  restic -r "$REPO" restore "$snapshot" --target "$target"

  log "✓ Snapshot restauré dans : $target"
}

# ── Main ──────────────────────────────────────
usage() {
  echo "Usage: $0 <commande> [args]"
  echo ""
  echo "Commandes:"
  echo "  list                          Lister les snapshots"
  echo "  file <path> [snapshot-id]     Restaurer un fichier"
  echo "  project <name> [snapshot-id]  Restaurer un projet"
  echo "  snapshot [snapshot-id]        Restaurer un snapshot complet"
  echo ""
  echo "Exemples:"
  echo "  $0 list"
  echo "  $0 file Users/jeremiealcaraz/c/dotfiles/nvim/init.lua"
  echo "  $0 project infra"
  echo "  $0 project dotfiles abc1234"
  echo "  $0 snapshot latest"
}

main() {
  check_env

  case "${1:-}" in
    pick)     cmd_pick ;;
    list)     cmd_list ;;
    file)     cmd_file "${2:-}" "${3:-latest}" ;;
    project)  cmd_project "${2:-}" "${3:-latest}" ;;
    snapshot) cmd_snapshot "${2:-latest}" ;;
    *)        usage; exit 1 ;;
  esac
}

main "$@"
