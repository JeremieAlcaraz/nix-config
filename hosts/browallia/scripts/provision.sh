#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
HOST_DIR="$ROOT/hosts/browallia"
IMAGE_ENV="$HOST_DIR/services/browser-platform/cloud-init/image.env"
VENDOR_DATA="$HOST_DIR/services/browser-platform/cloud-init/vendor.yaml"
SSH_PUBLIC_KEY_FILE="${SSH_PUBLIC_KEY_FILE:-$HOME/c/dotfiles/ssh/public/id_ed25519_jeremie_mac.pub}"
PROXMOX_HOST="${PROXMOX_HOST:-root@daisy}"
VMID=161
NAME=browallia
STORAGE=local-zfs
BRIDGE=vmbr0
CORES=4
MEMORY_MB=8192
DISK_GB=64
SEED_NAME=browallia-seed.iso
CONFIRMATION="provision-browallia-vmid-161"

case "$MODE" in
  dry-run|apply) ;;
  *) echo "Usage: provision.sh [dry-run|apply]" >&2; exit 2 ;;
esac

# shellcheck source=/dev/null
source "$IMAGE_ENV"
IMAGE_NAME="debian-12-generic-amd64-${BROWALLIA_IMAGE_BUILD}.qcow2"

cat <<EOF
Browallia provisioning plan
  mode:          $MODE
  hypervisor:    $PROXMOX_HOST
  vm:            $NAME / VMID $VMID
  resources:     $CORES vCPU / $MEMORY_MB MiB / $DISK_GB GiB
  storage:       $STORAGE
  network:       virtio / $BRIDGE / DHCP
  image:         $BROWALLIA_IMAGE_URL
  image sha512:  $BROWALLIA_IMAGE_SHA512
  bootstrap:     NoCloud seed, locked password, SSH public key only
  safety:        never destroys or replaces an existing VM
EOF

[[ -f "$IMAGE_ENV" && -f "$VENDOR_DATA" ]] || { echo "missing versioned cloud source" >&2; exit 1; }
[[ -f "$SSH_PUBLIC_KEY_FILE" ]] || { echo "missing SSH public key: $SSH_PUBLIC_KEY_FILE" >&2; exit 1; }
[[ "$BROWALLIA_IMAGE_SHA512" =~ ^[0-9a-f]{128}$ ]] || { echo "invalid pinned SHA-512" >&2; exit 1; }
[[ "$MODE" == apply ]] || exit 0
[[ "${BROWALLIA_CONFIRM:-}" == "$CONFIRMATION" ]] || {
  echo "Refusing apply: set BROWALLIA_CONFIRM=$CONFIRMATION after reviewing the plan." >&2
  exit 1
}

for command in ssh scp mktemp; do
  command -v "$command" >/dev/null || { echo "missing command: $command" >&2; exit 127; }
done

workdir="$(mktemp -d "${TMPDIR:-/tmp}/browallia-seed.XXXXXX")"
cleanup() { rm -rf "$workdir"; }
trap cleanup EXIT
public_key="$(tr -d '\r\n' <"$SSH_PUBLIC_KEY_FILE")"

cat >"$workdir/user-data" <<EOF
#cloud-config
hostname: browallia
manage_etc_hosts: true
users:
  - name: jeremie
    gecos: Jeremie Alcaraz
    groups: [sudo]
    sudo: ALL=(ALL) NOPASSWD:ALL
    shell: /bin/bash
    lock_passwd: true
    ssh_authorized_keys:
      - $public_key
$(tail -n +2 "$VENDOR_DATA")
final_message: "Browallia cloud-init completed after \$UPTIME seconds"
EOF
cat >"$workdir/meta-data" <<'EOF'
instance-id: browallia-161
local-hostname: browallia
EOF
cat >"$workdir/network-config" <<'EOF'
version: 2
ethernets:
  primary:
    match:
      name: "en*"
    dhcp4: true
    dhcp6: false
EOF

if command -v hdiutil >/dev/null; then
  hdiutil makehybrid -iso -joliet -default-volume-name cidata -o "$workdir/$SEED_NAME" "$workdir" >/dev/null
elif command -v xorriso >/dev/null; then
  xorriso -as mkisofs -volid cidata -joliet -rock -output "$workdir/$SEED_NAME" \
    "$workdir/user-data" "$workdir/meta-data" "$workdir/network-config" >/dev/null 2>&1
elif command -v genisoimage >/dev/null; then
  genisoimage -quiet -output "$workdir/$SEED_NAME" -volid cidata -joliet -rock \
    "$workdir/user-data" "$workdir/meta-data" "$workdir/network-config"
else
  echo "need hdiutil, xorriso or genisoimage to build the NoCloud seed" >&2
  exit 127
fi

scp -q "$workdir/$SEED_NAME" "$PROXMOX_HOST:/tmp/$SEED_NAME"
ssh "$PROXMOX_HOST" bash -s -- \
  "$VMID" "$NAME" "$STORAGE" "$BRIDGE" "$CORES" "$MEMORY_MB" "$DISK_GB" \
  "$IMAGE_NAME" "$BROWALLIA_IMAGE_URL" "$BROWALLIA_IMAGE_SHA512" "$SEED_NAME" <<'REMOTE'
set -euo pipefail
VMID="$1"; NAME="$2"; STORAGE="$3"; BRIDGE="$4"; CORES="$5"; MEMORY_MB="$6"; DISK_GB="$7"
IMAGE_NAME="$8"; IMAGE_URL="$9"; IMAGE_SHA512="${10}"; SEED_NAME="${11}"

if qm status "$VMID" >/dev/null 2>&1; then
  config="$(qm config "$VMID")"
  grep -qx "name: $NAME" <<<"$config"
  grep -qx "cores: $CORES" <<<"$config"
  grep -qx "memory: $MEMORY_MB" <<<"$config"
  grep -q "^scsi0: ${STORAGE}:.*size=${DISK_GB}G" <<<"$config"
  grep -q "^net0: virtio=.*bridge=${BRIDGE}" <<<"$config"
  grep -qx 'agent: 1' <<<"$config"
  qm status "$VMID" | grep -q 'status: running' || qm start "$VMID"
  echo "Browallia already exists with the expected immutable identity; no replacement performed."
  rm -f "/tmp/$SEED_NAME"
  exit 0
fi

if qm list | awk 'NR>1 {print $2}' | grep -Fxq "$NAME"; then
  echo "Refusing creation: a different VM already uses name $NAME" >&2
  exit 1
fi

storage_json="$(pvesh get /storage/local --output-format json)"
contents="$(python3 -c 'import json,sys; print(json.load(sys.stdin).get("content", ""))' <<<"$storage_json")"
if ! tr ',' '\n' <<<"$contents" | grep -Fxq import; then
  pvesh set /storage/local --content "${contents},import" >/dev/null
fi

install -m 0644 "/tmp/$SEED_NAME" "/var/lib/vz/template/iso/$SEED_NAME"
rm -f "/tmp/$SEED_NAME"

if ! pvesm path "local:import/$IMAGE_NAME" >/dev/null 2>&1; then
  pvesh create /nodes/$(hostname)/storage/local/download-url \
    --content import --filename "$IMAGE_NAME" --url "$IMAGE_URL" \
    --checksum "$IMAGE_SHA512" --checksum-algorithm sha512 >/dev/null
fi

qm create "$VMID" --name "$NAME" --cores "$CORES" --sockets 1 --memory "$MEMORY_MB" \
  --cpu host --machine q35 --ostype l26 --scsihw virtio-scsi-single --agent 1 \
  --net0 "virtio,bridge=$BRIDGE" --ide2 "local:iso/$SEED_NAME,media=cdrom" \
  --scsi0 "$STORAGE:0,import-from=local:import/$IMAGE_NAME" --boot order=scsi0 \
  --serial0 socket --vga std --onboot 1 --tags automation,browser,browallia,daisy,production,vm
qm resize "$VMID" scsi0 "${DISK_GB}G"
qm start "$VMID"

for _ in $(seq 1 120); do
  if qm guest cmd "$VMID" ping >/dev/null 2>&1; then
    echo "Browallia created; QEMU Guest Agent is ready."
    exit 0
  fi
  sleep 3
done
echo "VM started but QEMU Guest Agent did not become ready within 360 seconds" >&2
exit 1
REMOTE
