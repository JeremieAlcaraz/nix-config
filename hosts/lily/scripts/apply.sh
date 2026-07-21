#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-dry-run}"
case "$MODE" in dry-run|apply) ;; *) echo "Usage: apply.sh [dry-run|apply]" >&2; exit 2 ;; esac
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
RUNTIME_FILE_SOURCE="${HOST_RUNTIME_ENV_FILE:-}" \
  "$ROOT/ops/proxmox/lxc-app-host/runtime-file.sh" --host lily --destination /opt/daisy-apps/documents/.env --mode 0600 "$MODE"
"$ROOT/hosts/daisy/scripts/app-native-node-deploy.sh" documents lily "$MODE"
"$ROOT/ops/proxmox/lxc-app-host/restic-setup.sh" --host lily --workload documents "$MODE"
