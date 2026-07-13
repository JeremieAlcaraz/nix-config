#!/usr/bin/env bash
set -euo pipefail

HOSTNAME_TO_CHECK="${1:host.tailnet.example}"
ATTEMPTS="${2:-30}"
SLEEP_SECONDS="${3:-2}"

log() { printf '[wait-tailscale-dns] %s\n' "$*" >&2; }

wait_for_dns() {
  local i
  for i in $(seq 1 "${ATTEMPTS}"); do
    if getent hosts "${HOSTNAME_TO_CHECK}" >/dev/null 2>&1; then
      log "${HOSTNAME_TO_CHECK} resolved"
      return 0
    fi
    sleep "${SLEEP_SECONDS}"
  done
  return 1
}

if wait_for_dns; then
  exit 0
fi

log "${HOSTNAME_TO_CHECK} did not resolve via Tailscale DNS; restarting local tailscaled once"
if ! command -v systemctl >/dev/null 2>&1; then
  log "systemctl is unavailable; cannot restart tailscaled"
else
  systemctl restart tailscaled.service || systemctl restart tailscaled || true
fi

sleep 5

if wait_for_dns; then
  exit 0
fi

echo "${HOSTNAME_TO_CHECK} did not resolve via Tailscale DNS" >&2
exit 1
