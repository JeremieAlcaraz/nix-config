#!/usr/bin/env bash
set -euo pipefail

TARGET_IP="${CAMELLIA_TS_IP:-192.0.2.20}"
NEW_NAME="${CAMELLIA_HOSTNAME:-camellia}"
OLD_NAME="${CAMELLIA_OLD_HOSTNAME:-admin-j12zdotcom}"
SSH_TARGET="root@${TARGET_IP}"

log() { printf '[camellia-rename] %s\n' "$*"; }

log "connecting via stable Tailscale IP ${TARGET_IP}"
tailscale ssh "$SSH_TARGET" "
set -euo pipefail
current=\$(hostname)
echo \"current_hostname=\$current\"
if [ \"\$current\" != '${NEW_NAME}' ]; then
  if command -v hostnamectl >/dev/null 2>&1; then
    hostnamectl set-hostname '${NEW_NAME}'
  else
    printf '%s\n' '${NEW_NAME}' > /etc/hostname
    hostname '${NEW_NAME}'
  fi
fi
if command -v tailscale >/dev/null 2>&1; then
  if tailscale set --help >/dev/null 2>&1 && tailscale set --hostname='${NEW_NAME}' >/dev/null 2>&1; then
    echo 'tailscale_hostname_set=${NEW_NAME}'
  else
    echo 'tailscale set --hostname unavailable; keeping OS hostname as source of truth' >&2
  fi
fi
hostname
"

log "waiting for MagicDNS/dashboard rename to converge"
sleep 5

tailscale ssh "$SSH_TARGET" 'tailscale status --self --json | sed -n "1,80p"'

if tailscale ssh "root@${NEW_NAME}" 'hostname; whoami' >/tmp/camellia-rename-check.out 2>/tmp/camellia-rename-check.err; then
  cat /tmp/camellia-rename-check.out
  log "Tailscale SSH works through ${NEW_NAME}"
else
  log "Tailscale SSH by new name not ready yet; IP access still works"
  cat /tmp/camellia-rename-check.err >&2 || true
  log "try again later: tailscale ssh root@${NEW_NAME}"
fi
