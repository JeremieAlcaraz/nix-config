#!/usr/bin/env bash
set -euo pipefail

HOST="${DAISY_HOST:-daisy}"
SSH_TARGET="${DAISY_SSH_TARGET:-root@${HOST}}"

ssh -o BatchMode=yes -o ConnectTimeout=10 "$SSH_TARGET" 'set -euo pipefail
  echo "== identity =="
  test "$(hostname -s)" = daisy
  hostname
  echo
  echo "== pve =="
  pveversion
  echo
  echo "== storage =="
  pvesm status | grep -E "(^Name|^local-zfs[[:space:]].*active)"
  echo
  echo "== zfs =="
  zpool status -x rpool | grep -Eq "pool .rpool. is healthy|all pools are healthy"
  echo
  echo "== tailscale =="
  tailscale status --self --json | jq -e '\''.Self.HostName == "daisy" and ((.Self.DNSName | sub("\\.$"; "")) == "host.tailnet.example")'\'' >/dev/null
  tailscale ip -4
  echo
  echo "== monitoring =="
  systemctl is-active --quiet prometheus-node-exporter
  ss -ltn | grep -q ":9100"
  echo "Daisy host check OK"
'
