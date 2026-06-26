#!/usr/bin/env bash
set -euo pipefail

CTID="${HYACINTH_CTID:-113}"
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
OLD_RUNTIME_DIR="${HYACINTH_OLD_RUNTIME_DIR:-/root/c/agents/harness/hermes-runtime}"
NEW_RUNTIME_DIR="${HYACINTH_RUNTIME_DIR:-/root/.local/state/hermes-runtime}"

log() { printf '[hyacinth-runtime-layout] %s\n' "$*"; }
fail() { printf '[hyacinth-runtime-layout] ERROR: %s\n' "$*" >&2; exit 1; }

pct_sh() {
  local script="$1"
  ssh "$PROXMOX_NODE" "pct exec ${CTID} -- sh -lc $(printf '%q' "$script")"
}

log "checking CT ${CTID} is running"
ssh "$PROXMOX_NODE" "pct status '${CTID}' | grep -q 'status: running'"

log "ensuring mutable runtime exists at ${NEW_RUNTIME_DIR}"
pct_sh "set -e
old='$OLD_RUNTIME_DIR'
new='$NEW_RUNTIME_DIR'
mkdir -p \"\$new\"
if [ -d \"\$old\" ]; then
  for d in cron memories pairing platforms sessions logs; do
    if [ -d \"\$old/\$d\" ] && [ ! -e \"\$new/\$d\" ]; then
      mkdir -p \"\$new/\$d\"
      cp -a \"\$old/\$d/.\" \"\$new/\$d/\" 2>/dev/null || true
    fi
  done
  for f in config.yaml SOUL.md .env auth.json channel_directory.json gateway_state.json matrix_threads.json .hermes_history state.db state.db-shm state.db-wal; do
    if [ -e \"\$old/\$f\" ] && [ ! -e \"\$new/\$f\" ]; then
      cp -a \"\$old/\$f\" \"\$new/\$f\"
    fi
  done
fi
chown -R root:root \"\$new\"
chmod 700 \"\$new\"
chmod 600 \"\$new/auth.json\" \"\$new/config.yaml\" \"\$new/.env\" 2>/dev/null || true

test -f \"\$new/config.yaml\"
test -f \"\$new/auth.json\"
test -f \"\$new/.env\"
"

log "OK"
