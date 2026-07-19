#!/usr/bin/env bash
set -euo pipefail

HOST="${DAISY_HOST:-daisy}"
SSH_TARGET="${DAISY_SSH_TARGET:-root@${HOST}}"

ssh -o BatchMode=yes -o ConnectTimeout=10 "${SSH_TARGET}" 'set -euo pipefail
  echo "== identity =="
  hostname
  echo
  echo "== pve =="
  pveversion
  echo
  echo "== storage =="
  pvesm status
  echo
  echo "== zfs =="
  zpool status rpool
  echo
  echo "== tailscale =="
  if command -v tailscale >/dev/null 2>&1; then
    tailscale ip -4 || true
  else
    echo "tailscale command not found"
  fi
  echo
  echo "== monitoring =="
  systemctl is-active prometheus-node-exporter
  ss -ltnp | grep :9100
  echo
  echo "== primrose calendar worker CT =="
  pct status 131 | grep -q "status: running"
  pct config 131 | grep -qx "hostname: primrose"
  pct config 131 | grep -q "tags: .*cal-worker"
  echo "primrose CT running"
'
