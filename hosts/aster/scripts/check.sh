#!/usr/bin/env bash
set -euo pipefail

CTID="${ASTER_CTID:-112}"

log() { printf '[aster-check] %s\n' "$*"; }

pct_sh() {
  local script="$1"
  ssh crocus "pct exec ${CTID} -- sh -lc $(printf '%q' "${script}")"
}

log "checking Proxmox CT ${CTID} is running"
ssh crocus "pct status ${CTID} | grep -q 'status: running'"

log "checking Tailscale self identity"
pct_sh "tailscale status --self >/dev/null"

log "checking Chromium"
pct_sh "chromium --version >/dev/null"

log "checking Xvfb binary"
pct_sh "command -v Xvfb >/dev/null"

log "checking Neovim"
pct_sh "nvim --version | head -1 >/dev/null"

log "checking tmux"
pct_sh "tmux -V >/dev/null"

log "checking Python"
pct_sh "python3 --version >/dev/null"

log "checking future pi prerequisites as warnings"
for tool in node npm git rg rsync unzip; do
  if pct_sh "command -v ${tool} >/dev/null" >/dev/null 2>&1; then
    log "optional ${tool}: present"
  else
    log "optional ${tool}: missing (expected until pi prerequisite task)"
  fi
done

log "OK"
