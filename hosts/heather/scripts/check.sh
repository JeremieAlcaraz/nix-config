#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"

# Read-only: validates the declared machine and the separately deployed runtime.
"$ROOT/ops/proxmox/lxc-app-host/provision-host.sh" --host heather check
command -v tailscale >/dev/null 2>&1 || { echo "tailscale CLI is required" >&2; exit 127; }
tailscale ssh root@heather 'test -x /opt/infra/mimihome/check-runtime.sh && /opt/infra/mimihome/check-runtime.sh'
if [[ "$(yq -r '.spec.backup.configured' "$ROOT/hosts/heather/inventory.yaml")" == true ]]; then
  "$ROOT/hosts/heather/services/mimihome/backup/check.sh"
fi
if jq -e '.services[] | select(.name == "mimihome")' "$ROOT/ops/tailscale/services.json" >/dev/null; then
  "$ROOT/hosts/heather/services/mimihome/check-publication.sh"
fi

printf '%s\n' 'Heather machine, Mimihome runtime, backup and private publication checks passed.'
