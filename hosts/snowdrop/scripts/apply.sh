#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"

case "$MODE" in
  dry-run)
    exec "$ROOT/ops/proxmox/qemu-host/reconcile-identity.py" --host snowdrop dry-run
    ;;
  apply)
    exec "$ROOT/ops/proxmox/qemu-host/reconcile-identity.py" --host snowdrop apply --confirm snowdrop:111
    ;;
  *)
    echo "Usage: apply.sh [dry-run|apply]" >&2
    exit 2
    ;;
esac
