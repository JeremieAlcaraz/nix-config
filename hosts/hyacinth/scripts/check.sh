#!/usr/bin/env bash
set -euo pipefail

CTID="${HYACINTH_CTID:-136}"
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
SERVICE_NAME="${HYACINTH_SERVICE_NAME:-hermes-gateway.service}"
HERMES_DIR="${HYACINTH_DEST_DIR:-/root/.hermes}"
AGENT_DIR="${HYACINTH_AGENT_DIR:-/root/c/hermes-agent}"
WORKSPACES_DIR="${HYACINTH_WORKSPACES_DIR:-/root/c/workspaces}"
PLANNOTATOR_INPUTS_DIR="${HYACINTH_PLANNOTATOR_INPUTS_DIR:-${HERMES_DIR}/plannotator-inputs}"
GITEA_WORKSPACE_HOST_ALIAS="${HYACINTH_GITEA_WORKSPACE_HOST_ALIAS:host.tailnet.example}"
VENV_DIR="${HYACINTH_VENV_DIR:-${AGENT_DIR}/venv}"

log() { printf '[hyacinth-check] %s\n' "$*"; }

pct_sh() {
  local script="$1"
  ssh "$PROXMOX_NODE" "pct exec ${CTID} -- sh -lc $(printf '%q' "$script")"
}

log "checking Proxmox CT ${CTID} is running"
ssh "$PROXMOX_NODE" "pct status ${CTID} | grep -q 'status: running'"

log "checking Tailscale self identity"
pct_sh "tailscale status --self >/dev/null"

log "checking the declared Hermes release"
HYACINTH_CTID="$CTID" HYACINTH_PROXMOX_NODE="$PROXMOX_NODE" "$(dirname "$0")/install-hermes-release.sh" --verify

log "checking Hermes runtime files and source checkout"
pct_sh "test -d '$HERMES_DIR' && test -d '$AGENT_DIR' && test -x '$VENV_DIR/bin/python' && test -f '$HERMES_DIR/config.yaml' && test -f '$HERMES_DIR/auth.json' && test -f '$AGENT_DIR/pyproject.toml'"

log "checking HERMES_HOME is the hermes-config checkout and the hermes command"
pct_sh "set -e
  test -d '$HERMES_DIR/.git'
  test -d '$HERMES_DIR/skills' && test ! -L '$HERMES_DIR/skills'
  [ \"\$(readlink /root/.local/bin/hermes)\" = '$VENV_DIR/bin/hermes' ]
  [ \"\$(git -C '$HERMES_DIR' branch --show-current)\" = main ]
  outside=\"\$(git -C '$HERMES_DIR' status --porcelain | grep -v ' skills/' || true)\"
  [ -z \"\$outside\" ] || { echo \"hermes-config has changes outside skills/:\"; echo \"\$outside\"; exit 1; } >&2
  for p in config.yaml .env auth.json state.db memories sessions; do git -C '$HERMES_DIR' check-ignore -q \"\$p\"; done
  test -f '$HERMES_DIR/skills/plannotator-telegram/SKILL.md'
  test -f '$HERMES_DIR/skills/software-development/test-driven-development/SKILL.md'
  systemctl is-active --quiet hermes-config-sync.timer
"

log "checking Plannotator annotation roots"
pct_sh "set -e
  test -d '$WORKSPACES_DIR'
  test -d '$PLANNOTATOR_INPUTS_DIR'
  [ \"\$(stat -c '%U:%G %a' '$WORKSPACES_DIR')\" = 'root:root 755' ]
  [ \"\$(stat -c '%U:%G %a' '$PLANNOTATOR_INPUTS_DIR')\" = 'root:root 755' ]
"

log "checking workspace Gitea account access"
pct_sh "set -e
  test -f /root/.ssh/hyacinth-hermes-workspaces-ed25519
  grep -q 'BEGIN hyacinth workspaces git access' /root/.ssh/config
  ssh -o BatchMode=yes -T 'gitea@$GITEA_WORKSPACE_HOST_ALIAS' 2>&1 | grep -q 'successfully authenticated'
"

log "checking hermes-config Git remote access"
pct_sh "set -e
  test -f /root/.ssh/config
  ssh-keygen -F host.tailnet.example -f /root/.ssh/known_hosts >/dev/null
  git -C '$HERMES_DIR' fetch --dry-run origin >/dev/null
"

log "checking Hermes Clover provider secret and endpoint"
pct_sh "set -e
  test -f '$HERMES_DIR/.env'
  grep -q '^CLOVER_API_KEY=cpa_' '$HERMES_DIR/.env'
  key=\$(grep '^CLOVER_API_KEY=' '$HERMES_DIR/.env' | head -n1 | cut -d= -f2-)
  curl -sS --max-time 15 -H \"Authorization: Bearer \$key\" https://host.tailnet.example/v1/models | grep -q 'gpt-5.6-luna'
"

log "checking ${SERVICE_NAME}"
pct_sh "systemctl is-enabled ${SERVICE_NAME} >/dev/null && systemctl is-active --quiet ${SERVICE_NAME}"

log "checking Hermes API server for internal Plannotator callbacks"
pct_sh "set -e
  test -f '$HERMES_DIR/.env'
  grep -q '^API_SERVER_ENABLED=true' '$HERMES_DIR/.env'
  grep -q '^API_SERVER_HOST=127.0.0.1' '$HERMES_DIR/.env'
  grep -q '^API_SERVER_PORT=8642' '$HERMES_DIR/.env'
  key=\$(grep '^API_SERVER_KEY=' '$HERMES_DIR/.env' | head -n1 | cut -d= -f2-)
  [ \${#key} -ge 32 ]
  curl -sS --max-time 10 http://127.0.0.1:8642/health | grep -q 'ok'
"

log "checking gateway process count"
pct_sh "count=\$(ps axww -o command= | grep -c '[h]ermes_cli.main gateway run --replace' || true); [ \"\$count\" -eq 1 ]"

log "checking service points at split source/runtime paths"
pct_sh "systemctl cat ${SERVICE_NAME} | grep -q 'HERMES_HOME=$HERMES_DIR' && systemctl cat ${SERVICE_NAME} | grep -q 'ExecStart=$VENV_DIR/bin/python -m hermes_cli.main gateway run --replace'"

log "checking Plannotator CLI"
pct_sh "command -v plannotator >/dev/null && plannotator --help | grep -q 'plannotator annotate' && test -f /usr/local/share/plannotator/build-info"

log "checking Plannotator Hermes wrapper"
pct_sh "set -e
  command -v flock >/dev/null
  command -v hermes-plannotator-annotate >/dev/null
  hermes-plannotator-annotate --help | grep -q 'hermes-plannotator-annotate'
  hermes-plannotator-annotate --help | grep -q 'one active remote session at a time'
  hermes-plannotator-annotate --help | grep -q 'restricts local files/folders to approved roots'
  hermes-plannotator-annotate --help | grep -q 'Async mode (--async)'
  hermes-plannotator-annotate --help | grep -q 'Plannotator posts feedback to Hermes'
  hermes-plannotator-annotate --help | grep -q '/run/lock/hermes-plannotator.lock'
  hermes-plannotator-annotate --help | grep -q '/root/c/workspaces:/root/.hermes/plannotator-inputs'
"

log "checking recent service logs are readable"
pct_sh "journalctl -u ${SERVICE_NAME} -n 5 --no-pager >/dev/null"

log "OK"
