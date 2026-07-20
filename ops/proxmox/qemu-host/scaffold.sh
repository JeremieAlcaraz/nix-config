#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: scaffold.sh --host NAME --vmid ID --hypervisor NAME [options]

Options:
  --mode dry-run|apply   Default: dry-run
  --cores N              Default: 2
  --memory-mb N          Default: 2048
  --disk-gb N            Default: 32
  --storage NAME         Default: local-lvm
  --root PATH            Repository root override for tests

This command creates local repository files only. Generated scripts refuse
runtime mutation until host-specific implementation is reviewed.
EOF
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
HOST="" VMID="" HYPERVISOR="" MODE="dry-run"
CORES="2" MEMORY_MB="2048" DISK_GB="32" STORAGE="local-lvm"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --host) HOST="${2:?missing value for --host}"; shift 2 ;;
    --vmid) VMID="${2:?missing value for --vmid}"; shift 2 ;;
    --hypervisor) HYPERVISOR="${2:?missing value for --hypervisor}"; shift 2 ;;
    --mode) MODE="${2:?missing value for --mode}"; shift 2 ;;
    --cores) CORES="${2:?missing value for --cores}"; shift 2 ;;
    --memory-mb) MEMORY_MB="${2:?missing value for --memory-mb}"; shift 2 ;;
    --disk-gb) DISK_GB="${2:?missing value for --disk-gb}"; shift 2 ;;
    --storage) STORAGE="${2:?missing value for --storage}"; shift 2 ;;
    --root) ROOT="$(cd "${2:?missing value for --root}" && pwd)"; shift 2 ;;
    --help|-h) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

for value in "$HOST" "$HYPERVISOR" "$STORAGE"; do
  [[ "$value" =~ ^[a-z][a-z0-9-]*$ ]] || { echo "invalid name: ${value:-<empty>}" >&2; exit 2; }
done
for value in "$VMID" "$CORES" "$MEMORY_MB" "$DISK_GB"; do
  [[ "$value" =~ ^[0-9]+$ ]] || { echo "expected integer: ${value:-<empty>}" >&2; exit 2; }
done
(( VMID >= 100 && CORES >= 1 && MEMORY_MB >= 1 && DISK_GB >= 1 )) || {
  echo "VMID must be >= 100 and resources >= 1" >&2
  exit 2
}
case "$MODE" in dry-run|apply) ;; *) echo "invalid mode: $MODE" >&2; exit 2 ;; esac

HOST_DIR="$ROOT/hosts/$HOST"
[[ ! -e "$HOST_DIR" ]] || { echo "refusing existing host: $HOST_DIR" >&2; exit 1; }

cat <<EOF
$(printf '%s' "$MODE" | tr '[:lower:]' '[:upper:]'): scaffold first-class QEMU host
  host:       $HOST
  VMID:       $VMID
  parent:     $HYPERVISOR
  storage:    $STORAGE
  target:     $HOST_DIR

Local files only. No Proxmox, SSH, Tailscale, service, or data command will run.
  create: hosts/$HOST/{inventory.yaml,README.md,runbook.md}
  create: hosts/$HOST/scripts/{provision.sh,apply.sh,check.sh}
  create: hosts/$HOST/secrets/$HOST.yaml.example
EOF
[[ "$MODE" == "apply" ]] || exit 0

mkdir -p "$HOST_DIR/scripts" "$HOST_DIR/services" "$HOST_DIR/secrets"
render() {
  sed \
    -e "s/HOST_NAME/$HOST/g" \
    -e "s/HYPERVISOR_NAME/$HYPERVISOR/g" \
    -e "s/VMID/$VMID/g" \
    -e "s/CPU_CORES/$CORES/g" \
    -e "s/MEMORY_MB/$MEMORY_MB/g" \
    -e "s/DISK_GB/$DISK_GB/g" \
    -e "s/STORAGE_NAME/$STORAGE/g" \
    "$1" > "$2"
}
render "$SCRIPT_DIR/templates/inventory.yaml" "$HOST_DIR/inventory.yaml"
render "$SCRIPT_DIR/templates/README.md" "$HOST_DIR/README.md"
render "$SCRIPT_DIR/templates/runbook.md" "$HOST_DIR/runbook.md"
render "$SCRIPT_DIR/../lxc-app-host/templates/host/scripts/provision.sh" "$HOST_DIR/scripts/provision.sh"
render "$SCRIPT_DIR/../lxc-app-host/templates/host/scripts/apply.sh" "$HOST_DIR/scripts/apply.sh"
render "$SCRIPT_DIR/../lxc-app-host/templates/host/scripts/check.sh" "$HOST_DIR/scripts/check.sh"
render "$SCRIPT_DIR/../lxc-app-host/templates/host/secrets.yaml.example" "$HOST_DIR/secrets/$HOST.yaml.example"
chmod +x "$HOST_DIR/scripts/"*.sh

printf '\nCreated local QEMU scaffold: %s\n' "$HOST_DIR"
