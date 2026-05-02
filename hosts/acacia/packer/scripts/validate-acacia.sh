#!/usr/bin/env bash
set -euo pipefail

vmid="${1:?Usage: validate-acacia.sh <vmid>}"

if ! command -v qm >/dev/null 2>&1; then
  echo "ERROR: this script must run on a Proxmox node with qm available" >&2
  exit 1
fi

echo "== VM status =="
qm status "$vmid"

echo "== QEMU guest agent network interfaces =="
if ! qm guest cmd "$vmid" network-get-interfaces; then
  echo "ERROR: qemu-guest-agent is not responding" >&2
  exit 1
fi

echo "== Validation summary =="
echo "OK: VM $vmid is reachable through qemu-guest-agent. Check SSH/Tailscale from your workstation."
