#!/usr/bin/env bash
set -euo pipefail

usage() {
  echo "Usage: normalize.sh --host NAME [dry-run|check|apply] [--confirm NAME]" >&2
}
HOST=""
MODE="dry-run"
CONFIRM=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --host) HOST="${2:?missing host}"; shift 2 ;;
    --confirm) CONFIRM="${2:?missing confirmation}"; shift 2 ;;
    dry-run|check|apply) MODE="$1"; shift ;;
    *) usage; exit 2 ;;
  esac
done
[[ "$HOST" =~ ^[a-z][a-z0-9-]*$ ]] || { usage; exit 2; }
ROOT="${INFRA_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
INVENTORY="$ROOT/hosts/$HOST/inventory.yaml"
CHECKER="$ROOT/ops/proxmox/nixos-template-pair/check.py"
IDENTITY_CHECKER="$ROOT/ops/proxmox/nixos-template-pair/check-guest-identity.sh"
[[ -f "$INVENTORY" && -x "$CHECKER" && -x "$IDENTITY_CHECKER" ]] || { echo "missing inventory or checker for $HOST" >&2; exit 1; }
NODE="$(yq -r '.spec.placement.hypervisor' "$INVENTORY")"
VMID="$(yq -r '.spec.placement.vmid' "$INVENTORY")"
TAGS="$(yq -r '.metadata.tags | sort | join(";")' "$INVENTORY")"
DESCRIPTION='Node-local NixOS minimal QEMU template paired across Crocus and Muscari.'

cat <<EOF
NixOS template normalization plan
  canonical name: $HOST
  Proxmox:        $NODE / VMID $VMID
  tags:           $TAGS
  boot:           scsi0;net0
  ide2:           none,media=cdrom
  network guard:  link_down=1 until clone identity provisioning completes
  profile:        q35 + OVMF + QEMU agent + 4 cores + 4096 MiB
  disk policy:    preserve existing local-zfs volumes and content
EOF

if [[ "$MODE" == dry-run ]]; then
  echo "DRY RUN: no SSH, Proxmox, disk, template, clone or Notion mutation was performed."
  exit 0
fi
if [[ "$MODE" == check ]]; then
  "$CHECKER" --root "$ROOT" --host "$HOST"
  exec "$IDENTITY_CHECKER" --host "$HOST"
fi
[[ "$CONFIRM" == "$HOST" ]] || {
  echo "refusing apply: repeat with --confirm $HOST after reviewing the dry-run" >&2
  exit 1
}

EVIDENCE_DIR="${INFRA_EVIDENCE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/infra/nixos-template-pair}"
umask 077
mkdir -p "$EVIDENCE_DIR"
timestamp="$(date -u +%Y%m%dT%H%M%SZ)"
before="$EVIDENCE_DIR/$timestamp-$NODE-$VMID-$HOST-before.json"
tmp_before="$(mktemp "$EVIDENCE_DIR/.before.XXXXXX")"
trap 'rm -f "$tmp_before"' EXIT
ssh -o BatchMode=yes "root@$NODE" "pvesh get /nodes/$NODE/qemu/$VMID/config --output-format=json" >"$tmp_before"
jq . "$tmp_before" >"$before"
rm -f "$tmp_before"
jq -e --arg host "$HOST" '
  .template == 1
  and (.name == "template-minimal-nixos" or .name == $host)
  and .machine == "q35"
  and .bios == "ovmf"
  and ((.agent | tostring | split(",")[0]) == "1")
  and (.numa | tostring) == "0"
  and .serial0 == "socket"
  and (.cores | tostring) == "4"
  and (.memory | tostring) == "4096"
  and (.sockets | tostring) == "1"
  and .cpu == "x86-64-v2-AES"
  and .scsihw == "virtio-scsi-single"
  and .ostype == "l26"
  and (.scsi0 | test("^local-zfs:.*serial=learnix-root.*size=32G"))
  and (.efidisk0 | test("^local-zfs:.*efitype=4m.*pre-enrolled-keys=1"))
  and (.net0 | test("^virtio=.*bridge=vmbr0.*firewall=1"))
  and (.boot == "order=scsi0;ide2;net0" or .boot == "order=ide2;scsi0;net0" or .boot == "order=scsi0;net0")
  and ((.ide2 // "") | test("^(none(,media=cdrom)?|local:iso/[^,]+,media=cdrom(,size=[0-9]+K)?)$"))
' "$before" >/dev/null || {
  echo "refusing apply: foundational template, disk, firmware, network or identity drift" >&2
  exit 1
}
status="$(ssh -o BatchMode=yes "root@$NODE" "qm status '$VMID'" | awk -F': ' '/^status:/{print $2}')"
[[ "$status" == stopped ]] || { echo "refusing to mutate running VMID $VMID on $NODE" >&2; exit 1; }
printf 'Captured pre-change config: %s\n' "$before"
printf 'Captured pre-change config SHA-256: '
shasum -a 256 "$before" | awk '{print $1}'
NET0="$(jq -r '.net0' "$before")"
if [[ ",$NET0," != *,link_down=1,* ]]; then
  NET0="$NET0,link_down=1"
fi

# shellcheck disable=SC2029 # All interpolated values are validated repository declarations.
ssh -o BatchMode=yes "root@$NODE" "set -euo pipefail
qm set '$VMID' --name '$HOST'
qm set '$VMID' --ide2 none,media=cdrom --boot 'order=scsi0;net0'
qm set '$VMID' --net0 '$NET0'
qm set '$VMID' --tags '$TAGS' --description '$DESCRIPTION'
qm status '$VMID' | grep -q 'status: stopped'
qm config '$VMID' | grep -qx 'template: 1'
"
"$CHECKER" --root "$ROOT" --host "$HOST"
"$IDENTITY_CHECKER" --host "$HOST"
printf 'Template normalized: %s (%s VMID %s)\n' "$HOST" "$NODE" "$VMID"
