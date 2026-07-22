#!/usr/bin/env bash
# shellcheck disable=SC2029 # Validated values are intentionally expanded before remote pct execution.
set -euo pipefail

CTID="${CLOVER_CTID:-115}"
PROXMOX_NODE="${CLOVER_PROXMOX_NODE:-crocus}"
SERVICE_NAME="cliproxyapi-codex.service"
UNIT_SRC="hosts/clover/services/cliproxyapi/systemd/${SERVICE_NAME}"
UNIT_DEST="/etc/systemd/system/${SERVICE_NAME}"
CONFIG_PATH="/etc/cliproxyapi/config.yaml"
AUTH_DIR="/var/lib/cliproxyapi/auth"

log() { printf '[clover-apply] %s\n' "$*"; }

pct_sh() {
  local script="$1"
  ssh "$PROXMOX_NODE" "pct exec ${CTID} -- sh -lc $(printf '%q' "$script")"
}

log "ensuring CT exists"
hosts/clover/scripts/provision.sh

log "checking existing runtime config and auth state"
pct_sh "test -f '${CONFIG_PATH}' && test -d '${AUTH_DIR}' && command -v cliproxyapi >/dev/null"

log "installing systemd unit"
ssh "$PROXMOX_NODE" "pct exec ${CTID} -- mkdir -p /etc/systemd/system"
tar -C "$(dirname "$UNIT_SRC")" -czf - "$(basename "$UNIT_SRC")" | ssh "$PROXMOX_NODE" \
  "pct exec ${CTID} -- sh -lc 'set -e; tmp=\$(mktemp -d); tar -xzf - -C \"\$tmp\" 2>/dev/null; cp \"\$tmp/${SERVICE_NAME}\" \"${UNIT_DEST}\"; chmod 0644 \"${UNIT_DEST}\"; rm -rf \"\$tmp\"'"

log "enabling and restarting ${SERVICE_NAME}"
pct_sh "set -e
  systemctl daemon-reload
  systemctl enable ${SERVICE_NAME}
  systemctl restart ${SERVICE_NAME}
  sleep 2
  systemctl is-active --quiet ${SERVICE_NAME}
"

log "ensuring Tailscale Serve points to local CLIProxyAPI"
pct_sh "tailscale serve --yes --bg --https=443 http://127.0.0.1:9768 >/dev/null"

log "OK"
