#!/usr/bin/env bash
set -euo pipefail

CTID="${ASTER_CTID:-112}"
CROCUS_HOST="${ASTER_CROCUS_HOST:-crocus}"
PACKAGES=(
  ca-certificates
  chromium
  curl
  git
  neovim
  nodejs
  npm
  python3
  ripgrep
  rsync
  tar
  tmux
  unzip
  xvfb
)

log() { printf '[aster-bootstrap-prereqs] %s\n' "$*"; }

pkg_list() {
  printf '%q ' "${PACKAGES[@]}"
}

log "checking Proxmox CT ${CTID} is running"
ssh "${CROCUS_HOST}" "pct status ${CTID} | grep -q 'status: running'"

log "updating apt metadata inside CT ${CTID}"
ssh "${CROCUS_HOST}" "pct exec ${CTID} -- apt-get update"

log "installing pi worker prerequisite packages: ${PACKAGES[*]}"
ssh "${CROCUS_HOST}" "pct exec ${CTID} -- env DEBIAN_FRONTEND=noninteractive apt-get install -y $(pkg_list)"

log "installed versions"
ssh "${CROCUS_HOST}" "pct exec ${CTID} -- sh -lc '
  git --version
  rg --version | head -1
  node --version
  npm --version
  rsync --version | head -1
  curl --version | head -1
  tar --version | head -1
  unzip -v | head -1
  chromium --version
  command -v Xvfb
  nvim --version | head -1
  tmux -V
  python3 --version
'"

log "OK"
