#!/usr/bin/env bash
set -euo pipefail

: "${MIMIREMIND_API_TOKEN:?MIMIREMIND_API_TOKEN is required}"
MIMIREMIND_URL="${MIMIREMIND_URL:-http://host.tailnet.example:8787}"

printf 'MIMIREMIND_URL=%s\nMIMIREMIND_API_TOKEN=%s\n' "$MIMIREMIND_URL" "$MIMIREMIND_API_TOKEN" \
  | tailscale ssh root@jasmine '
      set -euo pipefail
      install -d -m 0755 /etc/mimirelation
      tmp=$(mktemp /etc/mimirelation/.mimiremind.env.XXXXXX)
      trap "rm -f \"$tmp\"" EXIT
      cat > "$tmp"
      chown root:root "$tmp"
      chmod 0600 "$tmp"
      mv -f "$tmp" /etc/mimirelation/mimiremind.env
    '

echo "Mimiremind credential installed on Jasmine without printing its value."
