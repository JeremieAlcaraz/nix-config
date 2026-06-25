#!/usr/bin/env bash
set -euo pipefail

CTID="${HYACINTH_CTID:-113}"
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
SERVICE_NAME="hermes-gateway.service"
UNIT_SRC="hosts/hyacinth/systemd/${SERVICE_NAME}"
UNIT_DEST="/etc/systemd/system/${SERVICE_NAME}"
HERMES_DIR="${HYACINTH_DEST_DIR:-/root/c/agents/harness/hermes-runtime}"
AGENT_DIR="${HYACINTH_AGENT_DIR:-/root/c/hermes-agent}"
VENV_DIR="${HYACINTH_VENV_DIR:-${AGENT_DIR}/venv}"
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

log "syncing Hermes runtime and source from marigold"
hosts/hyacinth/scripts/sync-runtime.sh

if [ "${HYACINTH_INSTALL_PLANNOTATOR:-1}" = "1" ]; then
  log "installing Plannotator CLI"
  hosts/hyacinth/scripts/install-plannotator.sh
else
  log "HYACINTH_INSTALL_PLANNOTATOR=0 set; skipping Plannotator CLI install"
fi

log "installing Plannotator Hermes wrapper"
hosts/hyacinth/scripts/install-plannotator-wrapper.sh

log "migrating legacy embedded runtime path if present"
pct_sh "set -e
  legacy=/root/c/agents/harness/hermes
  runtime='$HERMES_DIR'
  if [ -e \"\$legacy\" ] && [ ! -L \"\$legacy\" ] && [ \"\$legacy\" != \"\$runtime\" ]; then
    systemctl stop hermes-gateway.service 2>/dev/null || true
    mkdir -p \"\$runtime\"
    for d in memories sessions cron pairing platforms; do
      if [ -d \"\$legacy/\$d\" ]; then
        mkdir -p \"\$runtime/\$d\"
        cp -a \"\$legacy/\$d/.\" \"\$runtime/\$d/\" 2>/dev/null || true
      fi
    done
    for f in state.db state.db-shm state.db-wal channel_directory.json gateway_state.json matrix_threads.json .hermes_history; do
      if [ -e \"\$legacy/\$f\" ]; then cp -a \"\$legacy/\$f\" \"\$runtime/\$f\"; fi
    done
    backup=\"/root/c/agents/harness/hermes-embedded-backup-\$(date +%Y%m%d-%H%M%S)\"
    mv \"\$legacy\" \"\$backup\"
    ln -s hermes-runtime \"\$legacy\"
    echo \"migrated legacy runtime to \$runtime; old tree backed up at \$backup\"
  elif [ ! -e \"\$legacy\" ]; then
    ln -s hermes-runtime \"\$legacy\"
  fi
"

log "installing systemd unit"
ssh "$PROXMOX_NODE" "pct exec ${CTID} -- mkdir -p /etc/systemd/system"
tar -C "$(dirname "$UNIT_SRC")" -czf - "$(basename "$UNIT_SRC")" | ssh "$PROXMOX_NODE" \
  "pct exec ${CTID} -- sh -lc 'set -e; tmp=\$(mktemp -d); tar -xzf - -C \"\$tmp\" 2>/dev/null; cp \"\$tmp/${SERVICE_NAME}\" \"${UNIT_DEST}\"; chmod 0644 \"${UNIT_DEST}\"; rm -rf \"\$tmp\"'"

log "ensuring Python virtualenv exists and Hermes package/dependencies are current"
pct_sh "set -e
  cd '$AGENT_DIR'
  if [ ! -x '$VENV_DIR/bin/python' ]; then
    if ! python3 - <<'PY' >/dev/null 2>&1
import ensurepip
PY
    then
      py_pkg=\$(python3 - <<'PY'
import sys
print(f'python{sys.version_info.major}.{sys.version_info.minor}-venv')
PY
)
      apt-get update
      DEBIAN_FRONTEND=noninteractive apt-get install -y \"\$py_pkg\" python3-venv
    fi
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

log "stopping unmanaged Hermes gateway processes if present"
pct_sh "system_pid=\$(systemctl show -p MainPID --value hermes-gateway.service 2>/dev/null || true); ps axww -o pid=,command= | grep '[h]ermes_cli.main gateway run --replace' | awk '{print \$1}' | while read -r pid; do [ -n \"\$pid\" ] || continue; [ \"\$pid\" = \"\$system_pid\" ] || kill \"\$pid\"; done || true"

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
