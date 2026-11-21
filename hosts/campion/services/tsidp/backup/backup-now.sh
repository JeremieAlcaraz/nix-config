#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
case "$MODE" in
  dry-run) echo 'DRY RUN: run one encrypted tsidp backup on Campion and wait for completion.' ;;
  apply)
    [[ "$CONFIRMATION" == TSIDP-BACKUP-NOW-CAMPION ]] || { echo 'exact confirmation required: TSIDP-BACKUP-NOW-CAMPION' >&2; exit 2; }
    ssh -o BatchMode=yes -o ConnectTimeout=10 root@campion 'systemctl start tsidp-restic-backup.service; [[ "$(systemctl show -p Result --value tsidp-restic-backup.service)" == success ]]; journalctl -u tsidp-restic-backup.service -n 3 -o cat --no-pager | grep -E "prepared|snapshot"'
    ;;
  *) echo "usage: $0 [dry-run|apply] [confirmation]" >&2; exit 2 ;;
esac
