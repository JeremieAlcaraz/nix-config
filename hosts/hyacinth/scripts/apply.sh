#!/usr/bin/env bash
# shellcheck disable=SC2029 # Validated values are intentionally expanded before remote pct execution.
set -euo pipefail

CTID="${HYACINTH_CTID:-136}"
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
SERVICE_NAME="hermes-gateway.service"
UNIT_SRC="hosts/hyacinth/services/hermes-gateway/systemd/${SERVICE_NAME}"
UNIT_DEST="/etc/systemd/system/${SERVICE_NAME}"
APT_PACKAGES="git curl ca-certificates ffmpeg ripgrep build-essential pkg-config restic rclone"
HERMES_DIR="${HYACINTH_DEST_DIR:-/root/.hermes}"
AGENT_DIR="${HYACINTH_AGENT_DIR:-/root/c/hermes-agent}"
WORKSPACES_DIR="${HYACINTH_WORKSPACES_DIR:-/root/c/workspaces}"
PLANNOTATOR_INPUTS_DIR="${HYACINTH_PLANNOTATOR_INPUTS_DIR:-${HERMES_DIR}/plannotator-inputs}"
VENV_DIR="${HYACINTH_VENV_DIR:-${AGENT_DIR}/venv}"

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

# Debian packages Hermes tools rely on (voice: ffmpeg; search: ripgrep; native builds),
# plus restic/rclone for the runtime backup. Previously installed by hand on CT113.
log "ensuring declared Debian packages"
pct_sh "set -e
  export DEBIAN_FRONTEND=noninteractive
  need=''
  for p in ${APT_PACKAGES}; do dpkg -s \$p >/dev/null 2>&1 || need=\"\$need \$p\"; done
  if [ -n \"\$need\" ]; then apt-get update -q; apt-get install -y -q --no-install-recommends \$need; else echo 'packages already installed'; fi
"

log "attaching hermes-config (Git) to HERMES_HOME"
HYACINTH_HERMES_CONFIG_DIR="$HERMES_DIR" hosts/hyacinth/scripts/configure-hermes-config-checkout.sh

log "configuring workspace Gitea access from hyacinth"
hosts/hyacinth/scripts/configure-workspaces-git-access.sh

# services/hermes-gateway/release.json + uv.lock. An existing live link is never switched.
log "ensuring the pinned Hermes release is installed"
hosts/hyacinth/scripts/install-hermes-release.sh

log "ensuring the pinned Node runtime and browser tools"
hosts/hyacinth/scripts/install-hermes-node.sh

log "ensuring the pinned tirith security scanner"
hosts/hyacinth/scripts/install-tirith.sh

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

if [ "${HYACINTH_INSTALL_PLANNOTATOR:-1}" = "1" ]; then
  log "installing Plannotator CLI"
  hosts/hyacinth/scripts/install-plannotator.sh
else
  log "HYACINTH_INSTALL_PLANNOTATOR=0 set; skipping Plannotator CLI install"
fi

log "installing Plannotator Hermes wrapper"
hosts/hyacinth/scripts/install-plannotator-wrapper.sh

log "installing Plannotator Inbox (unit, backup script; backup timer only on hyacinth)"
bash hosts/hyacinth/services/plannotator-inbox/apply.sh

log "installing the Hermes Desktop backend (auth.env from 1Password, web UI, unit)"
hosts/hyacinth/scripts/install-desktop-backend.sh

log "installing systemd unit"
ssh "$PROXMOX_NODE" "pct exec ${CTID} -- mkdir -p /etc/systemd/system"
tar -C "$(dirname "$UNIT_SRC")" -czf - "$(basename "$UNIT_SRC")" | ssh "$PROXMOX_NODE" \
  "pct exec ${CTID} -- sh -lc 'set -e; tmp=\$(mktemp -d); tar -xzf - -C \"\$tmp\" 2>/dev/null; cp \"\$tmp/${SERVICE_NAME}\" \"${UNIT_DEST}\"; chmod 0644 \"${UNIT_DEST}\"; rm -rf \"\$tmp\"'"

log "checking the Hermes release imports"
pct_sh "'$VENV_DIR/bin/python' -I -c 'import hermes_cli.main; print(\"hermes import ok\")'"

log "stopping unmanaged Hermes gateway processes if present"
pct_sh "system_pid=\$(systemctl show -p MainPID --value hermes-gateway.service 2>/dev/null || true); ps axww -o pid=,command= | grep '[h]ermes_cli.main gateway run --replace' | awk '{print \$1}' | while read -r pid; do [ -n \"\$pid\" ] || continue; [ \"\$pid\" = \"\$system_pid\" ] || kill \"\$pid\"; done || true"

if [ "${HYACINTH_START:-1}" = "0" ]; then
  # Recreation rehearsal / prepared spare: never a second gateway polling the same bot.
  log "HYACINTH_START=0 set; ${SERVICE_NAME} installed but neither enabled nor started"
  pct_sh "set -e
    systemctl daemon-reload
    if systemctl is-enabled --quiet ${SERVICE_NAME} || systemctl is-active --quiet ${SERVICE_NAME}; then
      echo '${SERVICE_NAME} is enabled or active; refusing with HYACINTH_START=0' >&2; exit 1
    fi
  "
elif [ "${HYACINTH_RESTART:-0}" = "1" ]; then
  log "enabling ${SERVICE_NAME}"
  log "HYACINTH_RESTART=1 set; restarting ${SERVICE_NAME}"
  pct_sh "set -e
    systemctl daemon-reload
    systemctl enable ${SERVICE_NAME}
    systemctl restart ${SERVICE_NAME}
    sleep 3
    systemctl is-active --quiet ${SERVICE_NAME}
  "
else
  log "enabling ${SERVICE_NAME}"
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
