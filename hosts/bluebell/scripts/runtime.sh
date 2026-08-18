#!/usr/bin/env bash
set -euo pipefail

ACTION="${1:-status}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SERVICE_DIR="$ROOT/hosts/bluebell/services/content-dev"

command -v tailscale >/dev/null 2>&1 || { echo "tailscale CLI is required" >&2; exit 127; }

run_staged() {
  local entrypoint="$1" archive
  archive="$(mktemp)"
  trap 'rm -f "$archive"' RETURN
  tar -C "$SERVICE_DIR" -cf "$archive" check-prerequisites.sh check.sh smoke.sh
  tailscale ssh root@bluebell \
    "set -euo pipefail; stage=\$(mktemp -d); trap 'rm -rf \"\$stage\"' EXIT; tar -C \"\$stage\" -xf -; chmod 0755 \"\$stage\"/*.sh; \"\$stage/$entrypoint\"" \
    < "$archive"
  rm -f "$archive"
  trap - RETURN
}

case "$ACTION" in
  status)
    tailscale ssh root@bluebell 'systemctl status content-dev.service --no-pager'
    ;;
  logs)
    tailscale ssh root@bluebell 'journalctl -u content-dev.service -n 200 --no-pager'
    ;;
  check)
    run_staged check.sh
    tailscale ping -c 1 host.tailnet.example >/dev/null
    curl --fail --silent --show-error --output /dev/null https://host.tailnet.example/
    curl --fail --silent --show-error --output /dev/null https://host.tailnet.example/health
    ;;
  smoke)
    run_staged smoke.sh
    ;;
  restart)
    tailscale ssh root@bluebell 'systemctl restart content-dev.service && systemctl is-active --quiet content-dev.service'
    ;;
  *)
    echo "Usage: runtime.sh {status|logs|check|smoke|restart}" >&2
    exit 2
    ;;
esac
