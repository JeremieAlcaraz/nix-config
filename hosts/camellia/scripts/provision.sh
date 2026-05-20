#!/usr/bin/env bash
set -euo pipefail

CTID="${CAMELLIA_CTID:-114}"
CT_NAME="${CAMELLIA_CT_NAME:-camellia}"
PROXMOX_NODE="${CAMELLIA_PROXMOX_NODE:-crocus}"
PROVIDER_DIR="${CAMELLIA_PROVIDER_DIR:-$HOME/c/pve-ct-provider}"
MEMORY_MB="${CAMELLIA_MEMORY_MB:-1024}"
CORES="${CAMELLIA_CORES:-1}"
FULL_CLONE="${CAMELLIA_FULL_CLONE:-1}"
WAIT_TS_TIMEOUT="${CAMELLIA_WAIT_TS_TIMEOUT:-180}"

log() { printf '[camellia-provision] %s\n' "$*"; }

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
