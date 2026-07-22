#!/usr/bin/env bash
set -euo pipefail

# Create Acacia from the tested Ubuntu cloud seed template.
# Usage:
#   SSH_PUBLIC_KEY_FILE=~/code/dotfiles/ssh/public/id_ed25519_jeremie_mac.pub \
#     ./hosts/acacia/scripts/provision/create-acacia.sh [vmid] [name]

PROXMOX_HOST="${PROXMOX_HOST:-crocus}"
SOURCE_TEMPLATE_VMID="${SOURCE_TEMPLATE_VMID:-131}"
TARGET_VMID="${1:-120}"
TARGET_NAME="${2:-acacia}"
STORAGE="${STORAGE:-local-zfs}"
BRIDGE="${BRIDGE:-vmbr0}"
CORES="${CORES:-4}"
MEMORY_MB="${MEMORY_MB:-8192}"
BALLOON_MB="${BALLOON_MB:-2048}"
DISK_SIZE="${DISK_SIZE:-40G}"
CI_USER="${CI_USER:-ubuntu}"
CI_PASSWORD="${CI_PASSWORD:-TempPass123!}"
SSH_PUBLIC_KEY_FILE="${SSH_PUBLIC_KEY_FILE:-$HOME/c/dotfiles/ssh/public/id_ed25519_jeremie_mac.pub}"
WAIT_SEC="${WAIT_SEC:-180}"

log() { printf "\n[%s] %s\n" "$(date +%H:%M:%S)" "$*"; }
fatal() { echo "ERROR: $*" >&2; exit 1; }

[ -f "$SSH_PUBLIC_KEY_FILE" ] || fatal "SSH public key not found: $SSH_PUBLIC_KEY_FILE"
REMOTE_KEY="/tmp/acacia-$(basename "$SSH_PUBLIC_KEY_FILE")"

log "Copy SSH public key to ${PROXMOX_HOST}:${REMOTE_KEY}"
scp -q "$SSH_PUBLIC_KEY_FILE" "${PROXMOX_HOST}:${REMOTE_KEY}"

log "Create ${TARGET_NAME} (${TARGET_VMID}) from template ${SOURCE_TEMPLATE_VMID}"
ssh "$PROXMOX_HOST" bash -s -- \
  "$SOURCE_TEMPLATE_VMID" "$TARGET_VMID" "$TARGET_NAME" "$STORAGE" "$BRIDGE" \
  "$CORES" "$MEMORY_MB" "$BALLOON_MB" "$DISK_SIZE" "$CI_USER" "$CI_PASSWORD" "$REMOTE_KEY" "$WAIT_SEC" <<'REMOTE'
set -euo pipefail

SOURCE_TEMPLATE_VMID="$1"
TARGET_VMID="$2"
TARGET_NAME="$3"
STORAGE="$4"
BRIDGE="$5"
CORES="$6"
MEMORY_MB="$7"
BALLOON_MB="$8"
DISK_SIZE="$9"
CI_USER="${10}"
CI_PASSWORD="${11}"
REMOTE_KEY="${12}"
WAIT_SEC="${13}"

log() { printf "\n[%s] %s\n" "$(date +%H:%M:%S)" "$*"; }
fatal() { echo "ERROR: $*" >&2; exit 1; }
extract_ip() {
  grep -Eo '"ip-address"[[:space:]]*:[[:space:]]*"(10\.[0-9.]+|172\.[0-9.]+|192\.168\.[0-9.]+)"' \
    | head -n1 \
    | sed -E 's/.*"([0-9.]+)"/\1/'
}
wait_ip() {
  local vmid="$1" wait_sec="$2" start now raw ip
  start=$(date +%s)
  while true; do
    if qm guest cmd "$vmid" ping >/dev/null 2>&1; then
      raw=$(qm guest cmd "$vmid" network-get-interfaces 2>/dev/null || true)
      ip=$(printf "%s" "$raw" | extract_ip || true)
      if [ -n "$ip" ]; then
        printf "%s" "$ip"
        return 0
      fi
    fi
    now=$(date +%s)
    if [ $((now - start)) -gt "$wait_sec" ]; then
      return 1
    fi
    sleep 3
  done
}

[ -f "$REMOTE_KEY" ] || fatal "remote SSH key missing: $REMOTE_KEY"
qm config "$SOURCE_TEMPLATE_VMID" | grep '^template: 1' >/dev/null || fatal "source VMID ${SOURCE_TEMPLATE_VMID} is not a template"

log "Cleanup existing target ${TARGET_VMID}"
qm stop "$TARGET_VMID" >/dev/null 2>&1 || true
qm destroy "$TARGET_VMID" --purge >/dev/null 2>&1 || true

log "Full clone ${SOURCE_TEMPLATE_VMID} -> ${TARGET_VMID}"
qm clone "$SOURCE_TEMPLATE_VMID" "$TARGET_VMID" --name "$TARGET_NAME" --full 1 --storage "$STORAGE"

log "Apply resources, cloud-init, SSH key"
qm set "$TARGET_VMID" \
  --cores "$CORES" \
  --memory "$MEMORY_MB" \
  --balloon "$BALLOON_MB" \
  --cpu host \
  --net0 "virtio,bridge=${BRIDGE}" \
  --agent enabled=1 \
  --ipconfig0 ip=dhcp \
  --ciuser "$CI_USER" \
  --cipassword "$CI_PASSWORD" \
  --sshkeys "$REMOTE_KEY"
qm resize "$TARGET_VMID" scsi0 "$DISK_SIZE" >/dev/null 2>&1 || true

log "Start VM"
qm start "$TARGET_VMID"

log "Wait for QGA/private IPv4 (timeout ${WAIT_SEC}s)"
IP=$(wait_ip "$TARGET_VMID" "$WAIT_SEC") || {
  qm status "$TARGET_VMID" || true
  qm config "$TARGET_VMID" | sed -n '1,120p' || true
  fatal "timeout waiting for QGA/private IPv4"
}
echo "ACACIA_IP=$IP"

timeout 30 bash -lc "until nc -z '$IP' 22; do sleep 1; done"
echo "ACACIA_SSH_PORT=OK"
echo "ACACIA_QGA=OK"

cat <<EOF

SUCCESS
  vmid: ${TARGET_VMID}
  name: ${TARGET_NAME}
  ip:   ${IP}
  user: ${CI_USER}

Try:
  ssh ${CI_USER}@${IP}

EOF
REMOTE
