#!/usr/bin/env bash
set -euo pipefail

CTID="${ANEMONE_CTID:-132}"
CT_NAME="${ANEMONE_CT_NAME:-anemone}"
PROXMOX_NODE="${ANEMONE_PROXMOX_NODE:-crocus}"
PROVIDER_DIR="${ANEMONE_PROVIDER_DIR:-$HOME/c/pve-ct-provider}"
MEMORY_MB="${ANEMONE_MEMORY_MB:-2048}"
CORES="${ANEMONE_CORES:-2}"
FULL_CLONE="${ANEMONE_FULL_CLONE:-1}"
WAIT_TS_TIMEOUT="${ANEMONE_WAIT_TS_TIMEOUT:-240}"
TAGS="${ANEMONE_TAGS:-crocus;ct;production;anemone;pocketbase}"

log() { printf '[anemone-provision] %s\n' "$*"; }

existing_name="$(ssh "$PROXMOX_NODE" "pct config '$CTID' 2>/dev/null | sed -n 's/^hostname: //p'" || true)"
if [[ -n "$existing_name" && "$existing_name" != "$CT_NAME" ]]; then
  echo "refusing to reuse CTID $CTID: existing hostname is $existing_name, expected $CT_NAME" >&2
  exit 1
fi

if [[ -z "$existing_name" ]]; then
  log "CT $CTID is absent; provisioning a full clone via pve-ct-provider"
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
else
  log "CT $CTID already exists with the expected hostname"
fi

log "converging declared Proxmox configuration"
ssh "$PROXMOX_NODE" \
  "pct set '$CTID' --cores '$CORES' --memory '$MEMORY_MB' --swap 2048 --onboot 1 --tags '$TAGS' >/dev/null"

if ! ssh "$PROXMOX_NODE" "pct status '$CTID' | grep -q 'status: running'"; then
  log "starting CT $CTID"
  ssh "$PROXMOX_NODE" "pct start '$CTID'"
fi

log "waiting for Tailscale identity"
deadline=$((SECONDS + WAIT_TS_TIMEOUT))
until ssh "$PROXMOX_NODE" "pct exec '$CTID' -- tailscale status --self >/dev/null 2>&1"; do
  (( SECONDS < deadline )) || { echo "timed out waiting for Tailscale in CT $CTID" >&2; exit 1; }
  sleep 3
done

log "base host is provisioned; run just anemone-check"
