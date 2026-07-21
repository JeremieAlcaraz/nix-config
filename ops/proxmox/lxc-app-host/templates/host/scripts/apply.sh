#!/usr/bin/env bash
# INFRA_PLACEHOLDER: apply
set -euo pipefail

MODE="${1:-dry-run}"

case "$MODE" in
  dry-run)
    cat <<'EOF'
DRY RUN ONLY: host convergence is not implemented yet.
Implement and review this host-specific script before allowing an apply mode.
No SSH, package, service, Tailscale, or data mutation was performed.
EOF
    ;;
  apply)
    echo "Refusing apply: host-specific convergence is not implemented." >&2
    exit 1
    ;;
  *)
    echo "Usage: apply.sh [dry-run|apply]" >&2
    exit 2
    ;;
esac
