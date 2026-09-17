#!/usr/bin/env bash
set -euo pipefail

CONFIRMATION="${1:-}"
[[ "$CONFIRMATION" == restart:mimihome-assistant ]] || {
  echo "exact confirmation required: restart:mimihome-assistant" >&2
  exit 2
}

tailscale ssh root@heather 'set -euo pipefail
  # Process Compose exhausted the assistant restart budget. Its no-server mode
  # has no process-level control endpoint, so restart the containing unit.
  systemctl restart mimihome.service
  for _ in $(seq 1 45); do
    if systemctl is-active --quiet mimihome.service \
      && curl -fsS --max-time 2 http://127.0.0.1:8091/health >/dev/null 2>&1 \
      && curl -fsS --max-time 2 http://127.0.0.1:5173/ >/dev/null 2>&1; then
      echo "Mimihome assistant and web recovered"
      exit 0
    fi
    sleep 2
  done
  systemctl status mimihome.service --no-pager >&2 || true
  journalctl -u mimihome.service -n 120 --no-pager >&2 || true
  exit 1'
