#!/usr/bin/env bash
# shellcheck disable=SC2029 # Validated identifiers are intentionally expanded before remote qm checks.
set -euo pipefail

PROXMOX_HOST="${PROXMOX_HOST:-crocus}"
TARGET_VMID="${1:-120}"
CI_USER="${CI_USER:-ubuntu}"
SSH_PUBLIC_KEY_FILE="${SSH_PUBLIC_KEY_FILE:-$HOME/c/dotfiles/ssh/public/id_ed25519_jeremie_mac.pub}"

log() { printf "\n[%s] %s\n" "$(date +%H:%M:%S)" "$*"; }
fatal() { echo "ERROR: $*" >&2; exit 1; }

log "VM status"
ssh "$PROXMOX_HOST" "qm status ${TARGET_VMID}"

log "QGA ping"
ssh "$PROXMOX_HOST" "qm guest cmd ${TARGET_VMID} ping >/dev/null"

log "QGA interfaces"
ssh "$PROXMOX_HOST" "qm guest cmd ${TARGET_VMID} network-get-interfaces"

VM_IP=$(ssh "$PROXMOX_HOST" "qm guest cmd ${TARGET_VMID} network-get-interfaces | grep -Eo '\"ip-address\"[[:space:]]*:[[:space:]]*\"(10\.[0-9.]+|172\.[0-9.]+|192\.168\.[0-9.]+)\"' | head -n1 | sed -E 's/.*\"([0-9.]+)\"/\1/'")
[ -n "$VM_IP" ] || fatal "no private IPv4 found via QGA"

log "SSH port check: ${VM_IP}:22"
ssh "$PROXMOX_HOST" "nc -z ${VM_IP} 22"

if [ -f "$SSH_PUBLIC_KEY_FILE" ]; then
  log "Configured SSH public key fingerprint"
  ssh-keygen -lf "$SSH_PUBLIC_KEY_FILE"
  PUB_KEY_BODY=$(awk '{print $2}' "$SSH_PUBLIC_KEY_FILE")
  log "Guest authorized_keys contains configured public key"
  ssh "$PROXMOX_HOST" "qm guest exec ${TARGET_VMID} -- bash -lc 'grep -F \"${PUB_KEY_BODY}\" /home/${CI_USER}/.ssh/authorized_keys >/dev/null'" >/dev/null
else
  log "Skip local key presence check: key file not found (${SSH_PUBLIC_KEY_FILE})"
fi

cat <<EOF

VALIDATION OK
  vmid: ${TARGET_VMID}
  ip:   ${VM_IP}
  ssh:  ssh ${CI_USER}@${VM_IP}

EOF
