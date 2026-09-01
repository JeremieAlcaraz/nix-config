#!/usr/bin/env bash
set -euo pipefail

ACTION="${1:-status}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SERVICE_DIR="$ROOT/hosts/bluebell/services/content"

command -v tailscale >/dev/null 2>&1 || { echo "tailscale CLI is required" >&2; exit 127; }

run_staged() {
  local entrypoint="$1" archive
  archive="$(mktemp)"
  trap 'rm -f "$archive"' RETURN
  tar -C "$SERVICE_DIR" -cf "$archive" check-prerequisites.sh check.sh smoke.sh readonly-smoke.sh
  tailscale ssh root@bluebell \
    "set -euo pipefail; stage=\$(mktemp -d); trap 'rm -rf \"\$stage\"' EXIT; tar -C \"\$stage\" -xf -; chmod 0755 \"\$stage\"/*.sh; \"\$stage/$entrypoint\"" \
    < "$archive"
  rm -f "$archive"
  trap - RETURN
}

case "$ACTION" in
  status)
    tailscale ssh root@bluebell 'systemctl status content.service --no-pager'
    ;;
  logs)
    tailscale ssh root@bluebell 'journalctl -u content.service -n 200 --no-pager'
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
  readonly)
    fixture="$HOME/c/j12zcontent/content/.content-readonly-smoke.md"
    [[ ! -e "$fixture" ]] || { echo "local read-only fixture already exists" >&2; exit 1; }
    cleanup_fixture() {
      rm -f "$fixture"
      "$ROOT/ops/mutagen/live-mirror/live-mirror.sh" \
        "$ROOT/hosts/marigold/services/content-sync/live-mirror.json" flush >/dev/null 2>&1 || true
    }
    trap cleanup_fixture EXIT
    printf '# Temporary Content read-only smoke fixture.\n' >"$fixture"
    "$ROOT/ops/mutagen/live-mirror/live-mirror.sh" \
      "$ROOT/hosts/marigold/services/content-sync/live-mirror.json" flush
    run_staged readonly-smoke.sh
    cleanup_fixture
    trap - EXIT
    ;;
  restart)
    tailscale ssh root@bluebell 'systemctl restart content.service && systemctl is-active --quiet content.service'
    ;;
  *)
    echo "Usage: runtime.sh {status|logs|check|smoke|readonly|restart}" >&2
    exit 2
    ;;
esac
