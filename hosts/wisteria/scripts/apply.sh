#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-dry-run}"
case "$MODE" in dry-run|apply) ;; *) echo "Usage: apply.sh [dry-run|apply]" >&2; exit 2 ;; esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"

# 1. Decrypt SOPS secrets into runtime env file
SECRETS_FILE_SOURCE="${WISTERIA_SECRETS_FILE:-}" \
  "$ROOT/ops/proxmox/lxc-app-host/runtime-file.sh" --host wisteria --destination /etc/daisy-apps/wisteria/secrets.env --mode 0600 "$MODE"

# 2. Install iii + worker pi
"$ROOT/hosts/wisteria/scripts/install-iii.sh" "$MODE"

# 3. (Future) backup setup — disabled in V1 (TASK-PIIII-014 deferred)
# "$ROOT/ops/proxmox/lxc-app-host/restic-setup.sh" --host wisteria --workload iiiobservability "$MODE"