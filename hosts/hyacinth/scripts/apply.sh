#!/usr/bin/env bash
# shellcheck disable=SC2029 # Validated values are intentionally expanded before remote pct execution.
set -euo pipefail

CTID="${HYACINTH_CTID:-113}"
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
SERVICE_NAME="hermes-gateway.service"
UNIT_SRC="hosts/hyacinth/services/hermes-gateway/systemd/${SERVICE_NAME}"
UNIT_DEST="/etc/systemd/system/${SERVICE_NAME}"
HERMES_DIR="${HYACINTH_DEST_DIR:-/root/.hermes}"
AGENT_DIR="${HYACINTH_AGENT_DIR:-/root/c/hermes-agent}"
WORKSPACES_DIR="${HYACINTH_WORKSPACES_DIR:-/root/c/workspaces}"
PLANNOTATOR_INPUTS_DIR="${HYACINTH_PLANNOTATOR_INPUTS_DIR:-${HERMES_DIR}/plannotator-inputs}"
VENV_DIR="${HYACINTH_VENV_DIR:-${AGENT_DIR}/venv}"
INSTALL_EXTRAS="${HYACINTH_INSTALL_EXTRAS:-all}"

log() { printf '[hyacinth-apply] %s\n' "$*"; }

pct_sh() {
  local script="$1"
  ssh "$PROXMOX_NODE" "pct exec ${CTID} -- sh -lc $(printf '%q' "$script")"
}

log "ensuring CT exists"
hosts/hyacinth/scripts/provision.sh

# infra#902/#903: Hyacinth owns HERMES_HOME (/root/.hermes, restored from Restic,
# never copied from Marigold); it is also the hermes-config checkout (Gitea);
# secrets come from 1Password.
log "checking runtime state exists (restore HERMES_HOME from Restic first otherwise)"
pct_sh "test -f '$HERMES_DIR/config.yaml' && test -f '$HERMES_DIR/.env' && test -f '$HERMES_DIR/auth.json'" \
  || { log "ERROR: missing runtime state; see services/hermes-gateway/backup/README.md"; exit 1; }

log "attaching hermes-config (Git) to HERMES_HOME"
HYACINTH_HERMES_CONFIG_DIR="$HERMES_DIR" hosts/hyacinth/scripts/configure-hermes-config-checkout.sh

log "linking the hermes command to the release venv (default HERMES_HOME, no wrapper)"
pct_sh "set -e
  [ ! -L '$HERMES_DIR/skills' ] || { echo '$HERMES_DIR/skills is still a symlink (pre-#903 layout); run cutover-hermes-home.sh' >&2; exit 1; }
  mkdir -p /root/.local/bin
  ln -sfn '$VENV_DIR/bin/hermes' /root/.local/bin/hermes
"

log "injecting .env secrets from 1Password (needs the op-work tmux session)"
python3 hosts/hyacinth/scripts/hermes-env-secrets.py apply

log "configuring Hermes API server for internal callbacks"
hosts/hyacinth/scripts/configure-hermes-api-server.sh

log "checking model routing matches the declaration"
bash hosts/hyacinth/scripts/configure-models.sh dry-run | python3 -c 'import json,sys; r=json.load(sys.stdin); c=r["changes"]; c and sys.exit("model routing drift: run just hyacinth-models, then apply %s" % r["fingerprint"]); print("model routing up to date")'

log "checking Hermes settings match the declaration"
bash hosts/hyacinth/scripts/configure-settings.sh dry-run | python3 -c 'import json,sys; r=json.load(sys.stdin); c=r["changes"]; c and sys.exit("settings drift (%s): run just hyacinth-hermes-settings, then apply %s" % (", ".join(x["key"] for x in c), r["fingerprint"])); print("settings up to date")'

log "ensuring Plannotator annotation roots"
pct_sh "set -e
  mkdir -p '$WORKSPACES_DIR' '$PLANNOTATOR_INPUTS_DIR'
  chown root:root '$WORKSPACES_DIR' '$PLANNOTATOR_INPUTS_DIR'
  chmod 0755 '$WORKSPACES_DIR' '$PLANNOTATOR_INPUTS_DIR'
"

log "configuring workspace Gitea access from hyacinth"
hosts/hyacinth/scripts/configure-workspaces-git-access.sh

if [ "${HYACINTH_INSTALL_PLANNOTATOR:-1}" = "1" ]; then
  log "installing Plannotator CLI"
  hosts/hyacinth/scripts/install-plannotator.sh
else
  log "HYACINTH_INSTALL_PLANNOTATOR=0 set; skipping Plannotator CLI install"
fi

log "installing Plannotator Hermes wrapper"
hosts/hyacinth/scripts/install-plannotator-wrapper.sh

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
