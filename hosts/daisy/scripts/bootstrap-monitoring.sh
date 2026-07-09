#!/usr/bin/env bash
set -euo pipefail

HOST="${DAISY_HOST:-daisy}"
SSH_TARGET="${DAISY_SSH_TARGET:-root@${HOST}}"

ssh -o BatchMode=yes -o ConnectTimeout=10 "${SSH_TARGET}" 'set -euo pipefail
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq
  apt-get install -y prometheus-node-exporter
  systemctl enable --now prometheus-node-exporter
  systemctl is-active prometheus-node-exporter
  ss -ltnp | grep :9100
'
