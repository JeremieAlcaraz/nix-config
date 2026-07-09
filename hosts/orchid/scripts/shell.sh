#!/usr/bin/env bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

if [[ $# -eq 0 ]]; then
  ssh -i "$ORCHID_SSH_KEY" \
    -p "$ORCHID_SSH_PORT" \
    -o StrictHostKeyChecking=accept-new \
    -t "$ORCHID_TERMUX_USER@$ORCHID_SSH_HOST" \
    'exec bash -l' || \
  ssh -i "$ORCHID_SSH_KEY" \
    -p "$ORCHID_SSH_PORT" \
    -o StrictHostKeyChecking=accept-new \
    -t "$ORCHID_TERMUX_USER@$ORCHID_SSH_FALLBACK_HOST" \
    'exec bash -l'
  exit $?
fi

REMOTE_CMD="$*"
orchid_ssh_base "$REMOTE_CMD"
