#!/usr/bin/env bash
set -euo pipefail

usage() {
  echo "Usage: check-host-runtime.sh --host NAME" >&2
}

HOST=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --host) HOST="${2:?missing host}"; shift 2 ;;
    *) usage; exit 2 ;;
  esac
done
[[ "$HOST" =~ ^[a-z][a-z0-9-]*$ ]] || { usage; exit 2; }

ROOT="${INFRA_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
INVENTORY="$ROOT/hosts/$HOST/inventory.yaml"
[[ -f "$INVENTORY" ]] || { echo "missing inventory: $INVENTORY" >&2; exit 1; }

KIND="$(yq -r '.kind' "$INVENTORY")"
LIFECYCLE="$(yq -r '.metadata.lifecycle' "$INVENTORY")"
if [[ "$LIFECYCLE" == retired || "$LIFECYCLE" == missing ]]; then
  echo "runtime check intentionally external: $HOST lifecycle=$LIFECYCLE"
  exit 0
fi

case "$KIND" in
  proxmox-qemu|proxmox-lxc|template)
    NODE="$(yq -r '.spec.placement.hypervisor' "$INVENTORY")"
    if [[ "$KIND" == proxmox-lxc ]] || [[ "$KIND" == template && "$(yq -r '.spec.placement.guest_type' "$INVENTORY")" == lxc ]]; then
      GUEST_KIND=lxc
      ID="$(yq -r '.spec.placement.ctid' "$INVENTORY")"
    else
      GUEST_KIND=qemu
      ID="$(yq -r '.spec.placement.vmid' "$INVENTORY")"
    fi
    result="$(ssh -o BatchMode=yes "root@$NODE" "pvesh get /nodes/$NODE/$GUEST_KIND/$ID/status/current --output-format=json")"
    jq -e --arg id "$ID" '(.vmid | tostring) == $id and (.status | type == "string")' <<<"$result" >/dev/null
    printf 'OK runtime: %s %s/%s exists on %s status=%s\n' "$HOST" "$GUEST_KIND" "$ID" "$NODE" "$(jq -r .status <<<"$result")"
    ;;
  proxmox-node)
    result="$(ssh -o BatchMode=yes "root@$HOST" "pvesh get /nodes/$HOST/status --output-format=json")"
    jq -e '.uptime >= 0 and (.cpu | type == "number")' <<<"$result" >/dev/null
    printf 'OK runtime: Proxmox node %s is readable\n' "$HOST"
    ;;
  physical)
    if [[ "$(hostname -s | tr '[:upper:]' '[:lower:]')" == "$HOST" ]]; then
      actual="$(hostname -s | tr '[:upper:]' '[:lower:]')"
    else
      actual="$(ssh -o BatchMode=yes "$HOST" 'hostname -s' | tr '[:upper:]' '[:lower:]')"
    fi
    [[ "$actual" == "$HOST" ]] || { echo "hostname drift: actual=$actual expected=$HOST" >&2; exit 1; }
    printf 'OK runtime: physical host %s is reachable\n' "$HOST"
    ;;
  external-device)
    echo "external-device requires a host-specific read-only checker: $HOST" >&2
    exit 1
    ;;
  *)
    echo "unsupported host kind: $KIND" >&2
    exit 1
    ;;
esac
