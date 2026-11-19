#!/usr/bin/env bash
set -euo pipefail

CTID="${HYACINTH_CTID:-136}"
CT_NAME="${HYACINTH_CT_NAME:-hyacinth}"
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
PROVIDER_DIR="${HYACINTH_PROVIDER_DIR:-$HOME/c/pve-ct-provider}"
MEMORY_MB="${HYACINTH_MEMORY_MB:-2048}"
CORES="${HYACINTH_CORES:-2}"
FULL_CLONE="${HYACINTH_FULL_CLONE:-0}"
WAIT_TS_TIMEOUT="${HYACINTH_WAIT_TS_TIMEOUT:-180}"

log() { printf '[hyacinth-provision] %s\n' "$*"; }

if ssh "$PROXMOX_NODE" "pct status '$CTID' >/dev/null 2>&1"; then
  log "CT $CTID already exists on $PROXMOX_NODE"
  ssh "$PROXMOX_NODE" "pct config '$CTID' | grep -E '^(hostname|cores|memory|net0):' || true"
  exit 0
fi

log "CT $CTID is absent; provisioning via pve-ct-provider"
cd "$PROVIDER_DIR"
just check-syntax
CTID="$CTID" \
CT_NAME="$CT_NAME" \
MEMORY_MB="$MEMORY_MB" \
CORES="$CORES" \
FULL_CLONE="$FULL_CLONE" \
WAIT_TS_TIMEOUT="$WAIT_TS_TIMEOUT" \
PROXMOX_NODE="$PROXMOX_NODE" \
just ai-up
