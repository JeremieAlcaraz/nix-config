#!/usr/bin/env bash
set -euo pipefail

CTID="${HYACINTH_CTID:-113}"
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
SERVICE_NAME="${HYACINTH_SERVICE_NAME:-hermes-gateway.service}"

log() { printf '[hyacinth-check] %s\n' "$*"; }

pct_sh() {
  local script="$1"
  ssh "$PROXMOX_NODE" "pct exec ${CTID} -- sh -lc $(printf '%q' "$script")"
}

log "checking Proxmox CT ${CTID} is running"
ssh "$PROXMOX_NODE" "pct status ${CTID} | grep -q 'status: running'"

log "checking Tailscale self identity"
pct_sh "tailscale status --self >/dev/null"

log "checking Hermes runtime files"
pct_sh "test -d /root/c/agents/harness/hermes/hermes-agent && test -x /root/c/agents/harness/hermes/hermes-agent/venv/bin/python && test -f /root/c/agents/harness/hermes/config.yaml && test -f /root/c/agents/harness/hermes/auth.json"

log "checking ${SERVICE_NAME}"
pct_sh "systemctl is-enabled ${SERVICE_NAME} >/dev/null && systemctl is-active --quiet ${SERVICE_NAME}"

log "checking gateway process"
pct_sh "pgrep -af 'hermes_cli.main gateway run --replace' >/dev/null"

log "checking recent service logs are readable"
pct_sh "journalctl -u ${SERVICE_NAME} -n 5 --no-pager >/dev/null"

log "OK"
