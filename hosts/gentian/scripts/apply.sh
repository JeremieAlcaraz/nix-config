#!/usr/bin/env bash
set -euo pipefail
case "${1:-dry-run}" in
  dry-run) echo 'Lab sans application : aucun contenu à appliquer.' ;;
  apply) echo 'Aucune mutation de contenu : le provider fournit SSH/Tailscale ; exécuter just host-check gentian.' ;;
  *) echo 'Usage: apply.sh [dry-run|apply]' >&2; exit 2 ;;
esac
