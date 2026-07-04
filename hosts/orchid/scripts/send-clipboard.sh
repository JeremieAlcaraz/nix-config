#!/usr/bin/env bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

TEXT="${1:-Hello}"
PAYLOAD_B64="$(printf '%s' "$TEXT" | base64 | tr -d '\n')"
REMOTE_CMD="printf '%s' '$PAYLOAD_B64' | base64 -d | termux-clipboard-set"

orchid_ssh_base "$REMOTE_CMD"
echo "OK: clipboard updated on $ORCHID_SSH_TARGET"
