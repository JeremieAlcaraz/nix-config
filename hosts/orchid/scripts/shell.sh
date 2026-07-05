#!/usr/bin/env bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

if [[ $# -eq 0 ]]; then
  exec ssh -i "$ORCHID_SSH_KEY" \
    -p "$ORCHID_SSH_PORT" \
    -o StrictHostKeyChecking=accept-new \
    -t "$ORCHID_SSH_TARGET" \
    'exec bash -l'
fi

REMOTE_CMD="$*"
orchid_ssh_base "$REMOTE_CMD"
