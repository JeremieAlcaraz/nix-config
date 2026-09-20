#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SERVICE="$ROOT/hosts/petunia/services/mimimacro"

case "$MODE" in
  dry-run)
    cat <<'EOF'
Petunia convergence plan
  machine:       Daisy / CT 160 / Debian 12
  workload:      native systemd MimiMacro Hub
  listener:      127.0.0.1:7331
  persistent:    /var/lib/mimimacro
  credentials:   API token and MimiHome destination migrated separately
  publication:   svc:mimimacro cutover remains a separate workflow
EOF
    "$SERVICE/install-token.sh" dry-run
    "$SERVICE/migrate-state.sh" dry-run
    "$SERVICE/deploy-runtime.sh" dry-run
    ;;
  apply)
    [[ "${MIMIMACRO_RUNTIME_CONFIRMATION:-}" == MIMIMACRO-RUNTIME-PETUNIA ]] || {
      echo 'set MIMIMACRO_RUNTIME_CONFIRMATION=MIMIMACRO-RUNTIME-PETUNIA after explicit runtime approval' >&2
      exit 2
    }
    "$ROOT/ops/proxmox/lxc-app-host/provision-host.sh" --host petunia check
    "$SERVICE/deploy-runtime.sh" apply MIMIMACRO-RUNTIME-PETUNIA
    ;;
  *) echo "Usage: apply.sh [dry-run|apply]" >&2; exit 2 ;;
esac
