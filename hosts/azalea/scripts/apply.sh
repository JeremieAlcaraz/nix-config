#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-dry-run}"
case "$MODE" in dry-run|apply) ;; *) echo "Usage: apply.sh [dry-run|apply]" >&2; exit 2 ;; esac
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
"$ROOT/hosts/daisy/scripts/content-native-kiwifs-deploy.sh" azalea "$MODE"
"$ROOT/ops/proxmox/lxc-app-host/restic-setup.sh" --host azalea --workload content "$MODE"
