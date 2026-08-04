#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CTID="${MIMIFIT_CTID:-132}"
CT_NAME="${MIMIFIT_CT_NAME:-anemone}"
SOURCE_NODE="${MIMIFIT_SOURCE_NODE:-crocus}"
TARGET_NODE="${MIMIFIT_TARGET_NODE:-daisy}"
PROVIDER_DIR="${MIMIFIT_PROVIDER_DIR:-$HOME/c/pve-ct-provider}"
MEMORY_MB="${MIMIFIT_MEMORY_MB:-2048}"
CORES="${MIMIFIT_CORES:-2}"
WAIT_TS_TIMEOUT="${MIMIFIT_WAIT_TS_TIMEOUT:-240}"
TAGS="${MIMIFIT_TAGS:-daisy;ct;production;anemone;pocketbase;assistant;web}"

log() { printf '[anemone-provision] %s\n' "$*"; }

case "$MODE" in
  dry-run)
    cat <<EOF
DRY RUN: converge Anemone base LXC host
  CTID:          $CTID
  hostname:      $CT_NAME
  source node:   $SOURCE_NODE
  target node:   $TARGET_NODE
  resources:     ${CORES} cores, ${MEMORY_MB} MiB RAM, 2048 MiB swap
  provider:      $PROVIDER_DIR
  tags:          $TAGS

Apply would inspect CT132, create it from Seedling only if absent, migrate the
empty/base CT from Crocus only when required, converge its Proxmox settings,
and wait for Tailscale SSH. It would not install PocketBase or touch app data.

No Proxmox, SSH, Tailscale, service or data mutation was performed.
EOF
    exit 0
    ;;
  apply) ;;
  *)
    echo "Usage: provision.sh [dry-run|apply]" >&2
    exit 2
    ;;
esac

resource="$({ ssh "root@$TARGET_NODE" 'pvesh get /cluster/resources --type vm --output-format json'; } | python3 -c '
import json, sys
ctid = int(sys.argv[1])
for item in json.load(sys.stdin):
    if int(item.get("vmid", -1)) == ctid:
        print(item.get("node", ""), item.get("name", ""))
        break
' "$CTID")"
read -r current_node current_name <<<"$resource"

if [[ -n "${current_name:-}" && "$current_name" != "$CT_NAME" ]]; then
  echo "refusing CTID $CTID: existing hostname is $current_name, expected $CT_NAME" >&2
  exit 1
fi

if [[ -z "${current_node:-}" ]]; then
  log "CT $CTID is absent; creating a full clone from Seedling on $SOURCE_NODE"
  (
    cd "$PROVIDER_DIR"
    just check-syntax
    CTID="$CTID" \
    CT_NAME="$CT_NAME" \
    MEMORY_MB="$MEMORY_MB" \
    CORES="$CORES" \
    FULL_CLONE=1 \
    WAIT_TS_TIMEOUT="$WAIT_TS_TIMEOUT" \
    PROXMOX_NODE="$SOURCE_NODE" \
    just ai-up
  )
  current_node="$SOURCE_NODE"
fi

if [[ "$current_node" == "$SOURCE_NODE" ]]; then
  log "migrating empty/base CT $CTID from $SOURCE_NODE to $TARGET_NODE"
  ssh "$SOURCE_NODE" "pct migrate '$CTID' '$TARGET_NODE' --restart 1"
elif [[ "$current_node" != "$TARGET_NODE" ]]; then
  echo "refusing to migrate CT $CTID from unexpected node $current_node" >&2
  exit 1
else
  log "CT $CTID already runs on $TARGET_NODE"
fi

log "converging Anemone CT configuration"
ssh "root@$TARGET_NODE" \
  "pct set '$CTID' --cores '$CORES' --memory '$MEMORY_MB' --swap 2048 --onboot 1 --tags '$TAGS' --description 'MimiFit PocketBase and review-first assistant host; declarative source: ~/code/infra/hosts/anemone; native systemd runtimes only; no Docker/Podman/OCI' >/dev/null"

if ! ssh "root@$TARGET_NODE" "pct status '$CTID' | grep -q 'status: running'"; then
  ssh "root@$TARGET_NODE" "pct start '$CTID'"
fi

log "waiting for Tailscale SSH"
deadline=$((SECONDS + WAIT_TS_TIMEOUT))
until tailscale ssh "root@$CT_NAME" true >/dev/null 2>&1; do
  (( SECONDS < deadline )) || { echo "timed out waiting for Tailscale SSH to $CT_NAME" >&2; exit 1; }
  sleep 3
done

log "base host is on $TARGET_NODE; run just anemone-check"
