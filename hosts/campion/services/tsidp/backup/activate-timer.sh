#!/usr/bin/env bash
set -euo pipefail
[[ "${1:-}" == TSIDP-BACKUP-TIMER-CAMPION ]] || { echo 'exact confirmation required: TSIDP-BACKUP-TIMER-CAMPION' >&2; exit 2; }
ssh -o BatchMode=yes -o ConnectTimeout=10 root@campion 'set -e; [[ "$(systemctl show -p Result --value tsidp-restic-backup.service)" == success ]]; systemctl enable --now tsidp-restic-backup.timer; systemctl list-timers tsidp-restic-backup.timer --no-pager | sed -n 1,2p'
