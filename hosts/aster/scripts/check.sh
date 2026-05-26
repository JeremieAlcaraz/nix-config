#!/usr/bin/env bash
set -euo pipefail

CTID="${ASTER_CTID:-112}"

log() { printf '[aster-check] %s\n' "$*"; }

pct_sh() {
  local script="$1"
  ssh crocus "pct exec ${CTID} -- sh -lc $(printf '%q' "${script}")"
}

check_tool() {
  local label="$1"
  local command="$2"
  log "checking ${label}"
  pct_sh "${command} >/dev/null"
}

log "checking Proxmox CT ${CTID} is running"
ssh crocus "pct status ${CTID} | grep -q 'status: running'"

check_tool "Tailscale self identity" "tailscale status --self"
check_tool "Chromium" "chromium --version"
check_tool "Xvfb binary" "command -v Xvfb"
check_tool "Neovim" "nvim --version | head -1"
check_tool "tmux" "tmux -V"
check_tool "Python" "python3 --version"

log "checking pi worker prerequisites"
for tool in git rg node npm rsync curl tar unzip; do
  check_tool "${tool}" "command -v ${tool}"
done

log "OK"
