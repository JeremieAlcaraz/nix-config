#!/usr/bin/env bash
set -euo pipefail
HOST="${1:?host required}"
[[ "$HOST" == "anemone" ]] || { echo "remote-readonly only supports anemone" >&2; exit 2; }
tailscale ssh "root@$HOST" 'bash -seuo pipefail'
