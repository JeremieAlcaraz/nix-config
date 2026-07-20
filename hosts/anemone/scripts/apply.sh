#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"

case "$MODE" in
  dry-run)
    cat <<'EOF'
DRY RUN ONLY: MimiFit PocketBase convergence is not implemented yet.
A later dedicated issue must add the native systemd deployment, backup/restore,
secrets handling and local health checks before allowing apply.
No SSH, package, service, Tailscale or data mutation was performed.
EOF
    ;;
  apply)
    echo "Refusing apply: MimiFit native PocketBase convergence is not implemented." >&2
    exit 1
    ;;
  *)
    echo "Usage: apply.sh [dry-run|apply]" >&2
    exit 2
    ;;
esac
