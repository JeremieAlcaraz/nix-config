#!/usr/bin/env bash
set -euo pipefail

: "${MIMIREMIND_API_TOKEN:?MIMIREMIND_API_TOKEN is required}"

printf '%s\n' \
  'MIMIREMIND_URL=https://host.tailnet.example' \
  'MIMIREMIND_SOURCE=pi-worker' \
  "MIMIREMIND_API_TOKEN=$MIMIREMIND_API_TOKEN" \
  | tailscale ssh root@aster '
      set -euo pipefail
      install -d -m 0700 -o root -g root /etc/pi-worker
      tmp=$(mktemp /etc/pi-worker/.mimiremind.env.XXXXXX)
      trap "rm -f \"$tmp\"" EXIT
      cat > "$tmp"
      chown root:root "$tmp"
      chmod 0600 "$tmp"
      mv -f "$tmp" /etc/pi-worker/mimiremind.env
    '

echo 'MimiRemind credential installed on Aster without printing its value.'
