#!/usr/bin/env bash
# shellcheck disable=SC2029 # Validated CT identifiers are intentionally expanded before read-only pct checks.
set -euo pipefail

CTID="${ASTER_CTID:-112}"
CROCUS_HOST="${ASTER_CROCUS_HOST:-crocus}"

log() { printf '[aster-check] %s\n' "$*"; }

pct_sh() {
  local script="$1"
  ssh "${CROCUS_HOST}" "timeout --kill-after=5 30 pct exec ${CTID} -- sh -lc $(printf '%q' "${script}")"
}

check_tool() {
  local label="$1"
  local command="$2"
  log "checking ${label}"
  pct_sh "${command} >/dev/null 2>&1"
}

log "checking Proxmox CT ${CTID} is running"
ssh "${CROCUS_HOST}" "pct status ${CTID} | grep -q 'status: running'"

check_tool "Tailscale self identity" "tailscale status --self"
check_tool "Chromium" "chromium --version"
check_tool "Xvfb binary" "command -v Xvfb"
check_tool "Neovim" "nvim --version"
check_tool "tmux" "tmux -V"
check_tool "Python" "python3 --version"

log "checking pi worker prerequisites"
for tool in git rg node npm rsync curl tar unzip; do
  check_tool "${tool}" "command -v ${tool}"
done

log "checking pi release install"
check_tool "Node 22 runtime" "/opt/node-v22.19.0-linux-x64/bin/node --version"
check_tool "pi CLI" "/usr/local/bin/pi --help"
check_tool "pi coding-agent package" "test -d /opt/infra/pi/current/runtime/node_modules/@earendil-works/pi-coding-agent"

log "checking pi runtime sync"
check_tool "runtime harness" "test -d /srv/pi-worker/runtime/agents/harness/pi"
for dir in harness/pi/extensions harness/pi/packages harness/pi/subagents harness/pi/prompts mcp skills packages; do
  check_tool "runtime ${dir}" "test -d /srv/pi-worker/runtime/agents/${dir}"
done
check_tool "MimiRemind extension" "test -f /srv/pi-worker/runtime/agents/harness/pi/extensions/pi-mimiremind/index.ts"
check_tool "MimiRemind loaded once" "test \"\$(find /srv/pi-worker/runtime/agents/harness/pi/extensions -path '*mimiremind/index.ts' -type f | wc -l | tr -d ' ')\" = 1"
check_tool "legacy Reminderd extension absent" "test ! -e /srv/pi-worker/runtime/agents/harness/pi/extensions/reminderd && test ! -e /srv/pi-worker/runtime/agents/extensions"
check_tool "runtime auth symlink" "test -L /srv/pi-worker/runtime/agents/harness/pi/auth.json"
check_tool "runtime mcp-oauth symlink" "test -L /srv/pi-worker/runtime/agents/harness/pi/mcp-oauth"
check_tool "worker auth file" "test -f /etc/pi-worker/pi-harness/auth.json"
check_tool "worker auth dir permissions" "test \"\$(stat -c %a /etc/pi-worker/pi-harness)\" = 700"
check_tool "worker auth file permissions" "test \"\$(stat -c %a /etc/pi-worker/pi-harness/auth.json)\" = 600"
check_tool "worker auth ownership" "test \"\$(stat -c %U:%G /etc/pi-worker/pi-harness/auth.json)\" = root:root"
check_tool "remote settings paths" "! grep -R '~/code/agents\|~/code/agents\|~/\.pi/\|~/\.pi/' /srv/pi-worker/runtime/agents/harness/pi/settings.json"
check_tool "runtime exclusions" "! find /srv/pi-worker/runtime/agents \\( -name .git -o -name '*.env' -o \\( -path '/srv/pi-worker/runtime/agents/harness/pi/sessions/*' ! -type d \\) \\) | grep ."
check_tool "pi loads synced harness" "PROXMOX_CONFIG_PATH=/etc/pi-worker/proxmox.env PI_CODING_AGENT_DIR=/srv/pi-worker/runtime/agents/harness/pi /usr/local/bin/pi --offline --no-session --list-models"
check_tool "pi answers with synced harness" "cd /tmp && PROXMOX_CONFIG_PATH=/etc/pi-worker/proxmox.env PI_CODING_AGENT_DIR=/srv/pi-worker/runtime/agents/harness/pi timeout 28 /usr/local/bin/pi -p --no-session --no-tools --model clover/gpt-6-luna 'Reply only: OK' </dev/null | grep -q OK"
check_tool "stable MimiRemind service" "curl --noproxy '*' -fsS --max-time 12 https://host.tailnet.example/health | grep -Fq '\"ok\":true'"
check_tool "MimiRemind worker credential" "test -f /etc/pi-worker/mimiremind.env && test \"\$(stat -c '%U:%G:%a' /etc/pi-worker/mimiremind.env)\" = root:root:600 && grep -Fxq 'MIMIREMIND_URL=https://host.tailnet.example' /etc/pi-worker/mimiremind.env && grep -Fxq 'MIMIREMIND_SOURCE=pi-worker' /etc/pi-worker/mimiremind.env && grep -Eq '^MIMIREMIND_API_TOKEN=.+$' /etc/pi-worker/mimiremind.env"

log "checking pi task orchestration baseline"
check_tool "runs directory" "test -d /srv/pi-worker/runs"
check_tool "model catalog helper" "test -x /usr/local/libexec/aster-model-catalog"
check_tool "tmux server usable" "tmux start-server"

log "OK"
