#!/usr/bin/env bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

fail=0

echo "== Orchid facts =="
echo "canonical: $ORCHID_CANONICAL_NAME"
echo "current tailscale name: $ORCHID_CURRENT_TAILSCALE_NAME"
echo "ip: $ORCHID_TAILSCALE_IP"
echo "ssh target: $ORCHID_SSH_TARGET"
echo "ssh key: $ORCHID_SSH_KEY"

echo
echo "== Tailscale status =="
if tailscale status | grep -E "($ORCHID_CURRENT_TAILSCALE_NAME|$ORCHID_CANONICAL_NAME|$ORCHID_TAILSCALE_IP)"; then
  :
else
  echo "WARN: Orchid not found in tailscale status"
  fail=1
fi

echo
echo "== Tailscale ping =="
if tailscale ping --until-direct=false -c 2 "$ORCHID_TAILSCALE_IP"; then
  :
else
  echo "FAIL: Tailscale cannot reach Orchid"
  fail=1
fi

echo
echo "== SSH port =="
if orchid_tcp_check "$ORCHID_TAILSCALE_IP" "$ORCHID_SSH_PORT" 3; then
  :
else
  echo "FAIL: SSH port $ORCHID_SSH_PORT is closed or filtered"
  fail=1
fi

echo
echo "== Termux SSH probes =="
if [[ ! -f "$ORCHID_SSH_KEY" ]]; then
  echo "FAIL: SSH key not found: $ORCHID_SSH_KEY"
  fail=1
elif orchid_ssh_base 'set -e; echo "whoami=$(whoami)"; command -v termux-clipboard-set; command -v tmux; tmux ls 2>/dev/null || true'; then
  :
else
  echo "FAIL: SSH auth or Termux probe failed"
  fail=1
fi

exit "$fail"
