#!/usr/bin/env bash
set -euo pipefail

usage() {
  echo "Usage: check-guest-identity.sh --host NAME" >&2
}

HOST=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --host) HOST="${2:?missing host}"; shift 2 ;;
    *) usage; exit 2 ;;
  esac
done
[[ "$HOST" =~ ^[a-z][a-z0-9-]*$ ]] || { usage; exit 2; }

ROOT="${INFRA_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
INVENTORY="$ROOT/hosts/$HOST/inventory.yaml"
[[ -f "$INVENTORY" ]] || { echo "missing inventory for $HOST" >&2; exit 1; }
NODE="$(yq -r '.spec.placement.hypervisor' "$INVENTORY")"
VMID="$(yq -r '.spec.placement.vmid' "$INVENTORY")"
EXPECTED_GUEST_HOSTNAME="nixos-template"

ssh -o BatchMode=yes "root@$NODE" bash -s -- "$VMID" "$EXPECTED_GUEST_HOSTNAME" <<'REMOTE'
set -euo pipefail
VMID="$1"
EXPECTED_GUEST_HOSTNAME="$2"

status="$(qm status "$VMID" | awk -F': ' '/^status:/{print $2}')"
[[ "$status" == "stopped" ]] || { echo "identity check requires stopped VMID $VMID" >&2; exit 1; }
config="$(qm config "$VMID")"
grep -qx 'template: 1' <<<"$config" || { echo "VMID $VMID is not a template" >&2; exit 1; }
net0="$(sed -n 's/^net0: //p' <<<"$config")"
[[ ",$net0," == *,link_down=1,* ]] || { echo "VMID $VMID network guard link_down=1 is missing" >&2; exit 1; }
volid="$(sed -n 's/^scsi0: \([^,]*\).*/\1/p' <<<"$config")"
[[ -n "$volid" ]] || { echo "VMID $VMID scsi0 volume is missing" >&2; exit 1; }
disk="$(pvesm path "$volid")"
root_partition="${disk}-part2"
[[ -b "$root_partition" ]] || { echo "root partition not found: $root_partition" >&2; exit 1; }

mountpoint="$(mktemp -d)"
cleanup() {
  umount "$mountpoint" 2>/dev/null || true
  rmdir "$mountpoint" 2>/dev/null || true
}
trap cleanup EXIT
mount -o ro,noload "$root_partition" "$mountpoint"

profile_link="$(readlink "$mountpoint/nix/var/nix/profiles/system")"
profile="$(readlink "$mountpoint/nix/var/nix/profiles/$profile_link")"
etc_store="$(readlink "$mountpoint$profile/etc")"
hostname_store="$(readlink "$mountpoint$etc_store/hostname")"
guest_hostname="$(cat "$mountpoint$hostname_store")"
[[ "$guest_hostname" == "$EXPECTED_GUEST_HOSTNAME" ]] || {
  echo "guest hostname drift: actual=$guest_hostname expected=$EXPECTED_GUEST_HOSTNAME" >&2
  exit 1
}
[[ "$profile" == *-nixos-system-nixos-template-* ]] || {
  echo "active guest profile is not the neutral nixos-template generation: $profile" >&2
  exit 1
}
[[ ! -e "$mountpoint/var/lib/tailscale/tailscaled.state" ]] || {
  echo "persistent Tailscale state remains in VMID $VMID" >&2
  exit 1
}
[[ ! -s "$mountpoint/etc/machine-id" ]] || {
  echo "machine-id is not generalized in VMID $VMID" >&2
  exit 1
}
if find "$mountpoint/etc/ssh" -maxdepth 1 -type f -name 'ssh_host_*' -print -quit | grep -q .; then
  echo "SSH host keys remain in VMID $VMID" >&2
  exit 1
fi

echo "OK guest identity: VMID $VMID is neutral, offline and free of persistent Tailscale/machine/SSH identity"
REMOTE
