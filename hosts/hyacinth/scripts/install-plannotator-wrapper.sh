#!/usr/bin/env bash
# shellcheck disable=SC2029 # Validated values are intentionally expanded before remote pct execution.
set -euo pipefail

CTID="${HYACINTH_CTID:-113}"
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
WRAPPER_SRC="${HYACINTH_PLANNOTATOR_WRAPPER_SRC:-hosts/hyacinth/services/hermes-gateway/bin/hermes-plannotator-annotate}"
WRAPPER_DEST="${HYACINTH_PLANNOTATOR_WRAPPER_DEST:-/usr/local/bin/hermes-plannotator-annotate}"

log() { printf '[hyacinth-plannotator-wrapper] %s\n' "$*"; }
fail() { printf '[hyacinth-plannotator-wrapper] ERROR: %s\n' "$*" >&2; exit 1; }

pct_sh() {
  local script="$1"
  ssh "$PROXMOX_NODE" "pct exec ${CTID} -- sh -lc $(printf '%q' "$script")"
}

[ -f "$WRAPPER_SRC" ] || fail "wrapper source not found: $WRAPPER_SRC"
ssh "$PROXMOX_NODE" "pct status ${CTID} | grep -q 'status: running'" || fail "CT ${CTID} is not running on ${PROXMOX_NODE}"

log "installing ${WRAPPER_DEST} in CT ${CTID}"
COPYFILE_DISABLE=1 tar --format ustar -C "$(dirname "$WRAPPER_SRC")" -czf - "$(basename "$WRAPPER_SRC")" | ssh "$PROXMOX_NODE" \
  "pct exec ${CTID} -- sh -lc 'set -e; tmp=\$(mktemp -d); tar -xzf - -C \"\$tmp\"; install -m 0755 \"\$tmp/$(basename "$WRAPPER_SRC")\" \"${WRAPPER_DEST}\"; rm -rf \"\$tmp\"'"

log "validating installed wrapper"
pct_sh "set -e
  command -v '$WRAPPER_DEST' >/dev/null
  '$WRAPPER_DEST' --help | grep -q 'hermes-plannotator-annotate'
"

log "installed $WRAPPER_DEST"
