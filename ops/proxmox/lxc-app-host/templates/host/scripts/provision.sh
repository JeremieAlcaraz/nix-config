#!/usr/bin/env bash
# INFRA_PLACEHOLDER: provisioning
set -euo pipefail

MODE="${1:-dry-run}"

case "$MODE" in
  dry-run)
    cat <<'EOF'
DRY RUN ONLY: host provisioning is not implemented yet.
Implement and review this host-specific script before allowing an apply mode.
No Proxmox, Tailscale, SSH, service, or data mutation was performed.
EOF
    ;;
  apply)
    echo "Refusing apply: host-specific provisioning is not implemented." >&2
    exit 1
    ;;
  *)
    echo "Usage: provision.sh [dry-run|apply]" >&2
    exit 2
    ;;
esac
