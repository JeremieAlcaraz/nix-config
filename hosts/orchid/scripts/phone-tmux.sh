#!/usr/bin/env bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

ssh -i "$ORCHID_SSH_KEY" \
  -p "$ORCHID_SSH_PORT" \
  -o StrictHostKeyChecking=accept-new \
  "$ORCHID_TERMUX_USER@$ORCHID_SSH_HOST" \
  "tmux new-session -A -s '$ORCHID_TMUX_SESSION'" || \
ssh -i "$ORCHID_SSH_KEY" \
  -p "$ORCHID_SSH_PORT" \
  -o StrictHostKeyChecking=accept-new \
  "$ORCHID_TERMUX_USER@$ORCHID_SSH_FALLBACK_HOST" \
  "tmux new-session -A -s '$ORCHID_TMUX_SESSION'"
