#!/usr/bin/env bash
set -euo pipefail

HOST="${OSS_RUNTIME_HOST:-root@cosmos}"
SSH_TRANSPORT="${COSMOS_SSH_TRANSPORT:-tailscale}"

remote() {
  case "$SSH_TRANSPORT" in
    tailscale) tailscale ssh "$HOST" "$@" ;;
    openssh) ssh -o BatchMode=yes -o ConnectTimeout=10 "$HOST" "$@" ;;
    *) echo "Unsupported COSMOS_SSH_TRANSPORT: $SSH_TRANSPORT" >&2; exit 2 ;;
  esac
}

case "${1:-}" in
  status) remote "systemctl status oss-live.service --no-pager" ;;
  logs) remote "journalctl -u oss-live.service -n 150 --no-pager" ;;
  restart) remote "systemctl restart oss-live.service" ;;
  check)
    remote "/opt/daisy-apps/oss/check.sh local"
    curl --fail --silent --show-error --output /dev/null https://host.tailnet.example/
    curl --fail --silent --show-error --output /dev/null https://host.tailnet.example/api/health
    curl --fail --silent --show-error --output /dev/null https://host.tailnet.example/health
    ;;
  smoke)
    remote "/opt/daisy-apps/oss/smoke.sh"
    curl --fail --silent --show-error --output /dev/null https://host.tailnet.example/
    curl --fail --silent --show-error --output /dev/null https://host.tailnet.example/api/health
    curl --fail --silent --show-error --output /dev/null https://host.tailnet.example/health
    ;;
  *) echo "Usage: $0 {status|logs|restart|check|smoke}" >&2; exit 2 ;;
esac
