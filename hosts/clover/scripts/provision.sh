#!/usr/bin/env bash
set -euo pipefail

CTID="${CLOVER_CTID:-115}"
CT_NAME="${CLOVER_CT_NAME:-clover}"
PROXMOX_NODE="${CLOVER_PROXMOX_NODE:-crocus}"
PROVIDER_DIR="${CLOVER_PROVIDER_DIR:-$HOME/c/pve-ct-provider}"
MEMORY_MB="${CLOVER_MEMORY_MB:-2048}"
CORES="${CLOVER_CORES:-2}"
FULL_CLONE="${CLOVER_FULL_CLONE:-0}"
WAIT_TS_TIMEOUT="${CLOVER_WAIT_TS_TIMEOUT:-180}"

log() { printf '[clover-provision] %s\n' "$*"; }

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
