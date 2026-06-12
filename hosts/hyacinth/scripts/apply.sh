#!/usr/bin/env bash
set -euo pipefail

CTID="${HYACINTH_CTID:-113}"
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
SERVICE_NAME="hermes-gateway.service"
UNIT_SRC="hosts/hyacinth/systemd/${SERVICE_NAME}"
UNIT_DEST="/etc/systemd/system/${SERVICE_NAME}"
HERMES_DIR="${HYACINTH_DEST_DIR:-/root/c/agents/harness/hermes}"
AGENT_DIR="${HERMES_DIR}/hermes-agent"
VENV_DIR="${AGENT_DIR}/venv"
INSTALL_EXTRAS="${HYACINTH_INSTALL_EXTRAS:-all}"

log() { printf '[hyacinth-apply] %s\n' "$*"; }

pct_sh() {
  local script="$1"
  ssh "$PROXMOX_NODE" "pct exec ${CTID} -- sh -lc $(printf '%q' "$script")"
}

log "ensuring CT exists"
hosts/hyacinth/scripts/provision.sh

log "configuring Hermes Clover provider from declared runtime integration"
hosts/hyacinth/scripts/configure-clover-provider.sh

log "syncing Hermes runtime from marigold"
hosts/hyacinth/scripts/sync-runtime.sh

log "installing systemd unit"
ssh "$PROXMOX_NODE" "pct exec ${CTID} -- mkdir -p /etc/systemd/system"
tar -C "$(dirname "$UNIT_SRC")" -czf - "$(basename "$UNIT_SRC")" | ssh "$PROXMOX_NODE" \
  "pct exec ${CTID} -- sh -lc 'set -e; tmp=\$(mktemp -d); tar -xzf - -C \"\$tmp\" 2>/dev/null; cp \"\$tmp/${SERVICE_NAME}\" \"${UNIT_DEST}\"; chmod 0644 \"${UNIT_DEST}\"; rm -rf \"\$tmp\"'"

log "ensuring Python virtualenv exists and Hermes package/dependencies are current"
pct_sh "set -e
  cd '$AGENT_DIR'
  if [ ! -x '$VENV_DIR/bin/python' ]; then
    python3 -m venv '$VENV_DIR'
    '$VENV_DIR/bin/python' -m pip install --upgrade pip setuptools wheel
  fi
  export VIRTUAL_ENV='$VENV_DIR'
  export PATH='/root/.local/bin:$VENV_DIR/bin:'\"\$PATH\"
  if command -v uv >/dev/null 2>&1; then
    uv pip install -e '.[${INSTALL_EXTRAS}]'
  else
    '$VENV_DIR/bin/python' -m pip install -e '.[${INSTALL_EXTRAS}]'
  fi
  '$VENV_DIR/bin/python' -c 'import hermes_cli.main; print(\"hermes import ok\")'
"

log "stopping unmanaged Hermes gateway process if present"
pct_sh "pgrep -f '^/root/c/agents/harness/hermes/hermes-agent/venv/bin/python -m hermes_cli.main gateway run --replace$' | while read -r pid; do systemctl show -p MainPID --value hermes-gateway 2>/dev/null | grep -qx \"\$pid\" || kill \"\$pid\"; done || true"

log "enabling ${SERVICE_NAME}"
if [ "${HYACINTH_RESTART:-0}" = "1" ]; then
  log "HYACINTH_RESTART=1 set; restarting ${SERVICE_NAME}"
  pct_sh "set -e
    systemctl daemon-reload
    systemctl enable ${SERVICE_NAME}
    systemctl restart ${SERVICE_NAME}
    sleep 3
    systemctl is-active --quiet ${SERVICE_NAME}
  "
else
  pct_sh "set -e
    systemctl daemon-reload
    systemctl enable ${SERVICE_NAME}
    if systemctl is-active --quiet ${SERVICE_NAME}; then
      echo '${SERVICE_NAME} already active; not restarting without HYACINTH_RESTART=1'
    else
      systemctl start ${SERVICE_NAME}
      sleep 3
    fi
    systemctl is-active --quiet ${SERVICE_NAME}
  "
fi

log "OK"
