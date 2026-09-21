#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
case "$MODE" in
  dry-run) echo 'DRY RUN: trigger one encrypted MimiMacro backup on Petunia and wait for completion.' ;;
  apply)
    [[ "$CONFIRMATION" == MIMIMACRO-BACKUP-NOW-PETUNIA ]] || { echo 'exact confirmation required: MIMIMACRO-BACKUP-NOW-PETUNIA' >&2; exit 2; }
    tailscale ssh root@petunia '/opt/daisy-apps/_shared/restic-trigger.sh mimimacro 1800 5'
    ;;
  *) echo "usage: $0 [dry-run|apply] [confirmation]" >&2; exit 2 ;;
esac
