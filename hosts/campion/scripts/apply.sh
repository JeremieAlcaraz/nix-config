#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
case "${1:-dry-run}" in
  dry-run)
    echo 'DRY RUN: stage the pinned tsidp binary and inactive unit on campion (Daisy CT 162). No start or enrolment.'
    ;;
  apply)
    "$HERE/check.sh"
    ssh -o BatchMode=yes -o ConnectTimeout=10 root@daisy 'pct exec 162 -- /bin/bash -s' \
      < "$HERE/../services/tsidp/install-inactive.sh"
    ;;
  *) echo 'usage: apply.sh [dry-run|apply]' >&2; exit 2 ;;
esac
