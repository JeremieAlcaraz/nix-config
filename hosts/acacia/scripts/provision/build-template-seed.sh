#!/usr/bin/env bash
set -euo pipefail

# Build a reusable Ubuntu cloud template for Acacia on Proxmox.
# This intentionally avoids Packer: every step is visible, logged, and fail-fast.
#
# Usage:
#   SSH_PUBLIC_KEY_FILE=~/code/dotfiles/ssh/public/id_ed25519_jeremie_mac.pub \
#     ./hosts/acacia/scripts/provision/build-template-seed.sh [template_vmid]

PROXMOX_HOST="${PROXMOX_HOST:-crocus}"
TEMPLATE_VMID="${1:-131}"
TEMPLATE_NAME="${TEMPLATE_NAME:-template-ubuntu2404-acacia-seed}"
STORAGE="${STORAGE:-local-zfs}"
BRIDGE="${BRIDGE:-vmbr0}"
IMAGE_URL="${IMAGE_URL:-https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-amd64.img}"
IMAGE_PATH="${IMAGE_PATH:-/var/lib/vz/template/iso/ubuntu-24.04-server-cloudimg-amd64.img}"
SSH_PUBLIC_KEY_FILE="${SSH_PUBLIC_KEY_FILE:-$HOME/c/dotfiles/ssh/public/id_ed25519_jeremie_mac.pub}"
CI_USER="${CI_USER:-ubuntu}"
CI_PASSWORD="${CI_PASSWORD:-TempPass123!}"
DISK_SIZE="${DISK_SIZE:-20G}"
WAIT_SEC="${WAIT_SEC:-240}"
SMOKE_NAME="${SMOKE_NAME:-${TEMPLATE_NAME}-smoke}"

log() { printf "\n[%s] %s\n" "$(date +%H:%M:%S)" "$*"; }
fatal() { echo "ERROR: $*" >&2; exit 1; }

[ -f "$SSH_PUBLIC_KEY_FILE" ] || fatal "SSH public key not found: $SSH_PUBLIC_KEY_FILE"
REMOTE_KEY="/tmp/acacia-$(basename "$SSH_PUBLIC_KEY_FILE")"

log "Copy SSH public key to ${PROXMOX_HOST}:${REMOTE_KEY}"
scp -q "$SSH_PUBLIC_KEY_FILE" "${PROXMOX_HOST}:${REMOTE_KEY}"

log "Build template ${TEMPLATE_VMID} (${TEMPLATE_NAME}) on ${PROXMOX_HOST}"
ssh "$PROXMOX_HOST" bash -s -- \
  "$TEMPLATE_VMID" "$TEMPLATE_NAME" "$STORAGE" "$BRIDGE" "$IMAGE_URL" "$IMAGE_PATH" \
  "$REMOTE_KEY" "$CI_USER" "$CI_PASSWORD" "$DISK_SIZE" "$WAIT_SEC" "$SMOKE_NAME" <<'REMOTE'
set -euo pipefail

TEMPLATE_VMID="$1"
TEMPLATE_NAME="$2"
STORAGE="$3"
BRIDGE="$4"
IMAGE_URL="$5"
IMAGE_PATH="$6"
REMOTE_KEY="$7"
CI_USER="$8"
CI_PASSWORD="$9"
DISK_SIZE="${10}"
WAIT_SEC="${11}"
SMOKE_NAME="${12}"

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

command -v virt-customize >/dev/null 2>&1 || fatal "virt-customize missing on Proxmox host"
[ -f "$REMOTE_KEY" ] || fatal "remote SSH key missing: $REMOTE_KEY"

log "Cleanup previous VM/template ${TEMPLATE_VMID}"
qm stop "$TEMPLATE_VMID" >/dev/null 2>&1 || true
qm destroy "$TEMPLATE_VMID" --purge >/dev/null 2>&1 || true

log "Fetch Ubuntu cloud image if needed"
mkdir -p "$(dirname "$IMAGE_PATH")"
if [ ! -f "$IMAGE_PATH" ]; then
  curl -fL -o "$IMAGE_PATH" "$IMAGE_URL"
fi

log "Prepare image offline with qemu-guest-agent + ssh installed"
WORK_IMAGE="/tmp/${TEMPLATE_NAME}-${TEMPLATE_VMID}.img"
rm -f "$WORK_IMAGE"
cp "$IMAGE_PATH" "$WORK_IMAGE"
virt-customize -a "$WORK_IMAGE" --network \
  --install qemu-guest-agent,openssh-server,ca-certificates,curl \
  --run-command 'truncate -s 0 /etc/machine-id; rm -f /var/lib/dbus/machine-id; ln -sf /etc/machine-id /var/lib/dbus/machine-id' \
  --run-command 'apt-get clean'

log "Write minimal cloud-init snippet"
mkdir -p /var/lib/vz/snippets
SNIPPET="/var/lib/vz/snippets/acacia-seed.yaml"
cat > "$SNIPPET" <<YAML
#cloud-config
package_update: false
package_upgrade: false
package_reboot_if_required: false
ssh_pwauth: true
users:
  - default
  - name: ${CI_USER}
    lock_passwd: false
    sudo: ALL=(ALL) NOPASSWD:ALL
    shell: /bin/bash
chpasswd:
  expire: false
  list: |
    ${CI_USER}:${CI_PASSWORD}
runcmd:
  - systemctl start qemu-guest-agent || true
  - systemctl enable --now ssh || true
YAML

log "Create VM ${TEMPLATE_VMID}"
qm create "$TEMPLATE_VMID" \
  --name "$TEMPLATE_NAME" \
  --ostype l26 \
  --machine q35 \
  --cpu host \
  --sockets 1 \
  --cores 2 \
  --memory 2048 \
  --net0 "virtio,bridge=${BRIDGE}" \
  --scsihw virtio-scsi-single \
  --serial0 socket \
  --vga serial0 \
  --agent enabled=1
qm importdisk "$TEMPLATE_VMID" "$WORK_IMAGE" "$STORAGE"
qm set "$TEMPLATE_VMID" --scsi0 "${STORAGE}:vm-${TEMPLATE_VMID}-disk-0"
qm set "$TEMPLATE_VMID" --ide2 "${STORAGE}:cloudinit"
qm set "$TEMPLATE_VMID" --boot order=scsi0
qm resize "$TEMPLATE_VMID" scsi0 "$DISK_SIZE" >/dev/null
qm set "$TEMPLATE_VMID" \
  --ciuser "$CI_USER" \
  --cipassword "$CI_PASSWORD" \
  --sshkeys "$REMOTE_KEY" \
  --ipconfig0 ip=dhcp \
  --cicustom user=local:snippets/acacia-seed.yaml

log "Start and validate seed VM before templating"
qm start "$TEMPLATE_VMID"
IP=$(wait_ip "$TEMPLATE_VMID" "$WAIT_SEC") || {
  qm status "$TEMPLATE_VMID" || true
  qm config "$TEMPLATE_VMID" | sed -n '1,120p' || true
  fatal "timeout waiting for QGA/private IPv4"
}
echo "SEED_IP=$IP"
timeout 30 bash -lc "until nc -z '$IP' 22; do sleep 1; done"
echo "SEED_SSH_PORT=OK"

log "Clean guest identity/state before templating"
qm guest exec "$TEMPLATE_VMID" -- bash -lc 'set -e; cloud-init clean --logs || true; rm -f /etc/ssh/ssh_host_*; truncate -s 0 /etc/machine-id; rm -f /var/lib/dbus/machine-id; ln -sf /etc/machine-id /var/lib/dbus/machine-id; rm -f /var/lib/dhcp/* /var/lib/NetworkManager/*lease* 2>/dev/null || true; sync' >/dev/null

log "Stop and remove seed-only cloud-init override before templating"
qm stop "$TEMPLATE_VMID"
qm set "$TEMPLATE_VMID" --delete cicustom >/dev/null

log "Convert ${TEMPLATE_VMID} to template"
qm template "$TEMPLATE_VMID"
qm config "$TEMPLATE_VMID" | grep '^template: 1' >/dev/null
qm list | awk -v id="$TEMPLATE_VMID" 'NR==1 || $1==id'
rm -f "$WORK_IMAGE"
echo "SEED_TEMPLATE=OK"
REMOTE
