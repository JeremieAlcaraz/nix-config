#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOST="${OSS_RUNTIME_HOST:-root@host.tailnet.example}"

remote() { ssh -o BatchMode=yes -o ConnectTimeout=10 "$HOST" "$@"; }

case "${1:-}" in
  status) remote "systemctl status oss-live.service --no-pager" ;;
  logs) remote "journalctl -u oss-live.service -n 150 --no-pager" ;;
  restart) remote "systemctl restart oss-live.service" ;;
  check) remote "/opt/daisy-apps/oss/check.sh full" ;;
  smoke) remote "/opt/daisy-apps/oss/smoke.sh" ;;
  *) echo "Usage: $0 {status|logs|restart|check|smoke}" >&2; exit 2 ;;
esac
