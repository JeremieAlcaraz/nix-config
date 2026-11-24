#!/usr/bin/env bash
# Install the hermes-config sync timer on Hyacinth (idempotent). infra#902, #904, #917.
set -euo pipefail
CTID="${HYACINTH_CTID:-136}"
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
HERE="$(cd "$(dirname "$0")" && pwd)"
push() { ssh "$PROXMOX_NODE" "pct exec ${CTID} -- bash -c 'umask 022; cat > $2.tmp && chmod $3 $2.tmp && mv -f $2.tmp $2'" < "$HERE/$1"; }
ssh "$PROXMOX_NODE" "pct exec ${CTID} -- mkdir -p /usr/local/libexec"
push hermes-config-sync.sh /usr/local/libexec/hermes-config-sync.sh 0755
push hermes-config-skills.py /usr/local/libexec/hermes-config-skills.py 0755
push hermes-config-state.py /usr/local/libexec/hermes-config-state.py 0755
push hermes-config-sync.service /etc/systemd/system/hermes-config-sync.service 0644
push hermes-config-sync.timer /etc/systemd/system/hermes-config-sync.timer 0644
ssh "$PROXMOX_NODE" "pct exec ${CTID} -- bash -c 'systemctl daemon-reload && systemctl enable --now hermes-config-sync.timer && systemctl start hermes-config-sync.service; systemctl is-active hermes-config-sync.timer; journalctl -u hermes-config-sync.service -n 3 --no-pager -o cat'"
