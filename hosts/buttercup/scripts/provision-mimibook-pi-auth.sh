#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
MANIFEST="$ROOT/hosts/buttercup/secrets/buttercup.yaml"
AUTH_SOURCE="${MIMIBOOK_PI_AUTH_SOURCE:-$HOME/c/agents/harness/pi/auth.json}"
HOST="${BUTTERCUP_TAILSCALE_TARGET:-root@buttercup}"
CONFIRM="MIMIBOOK-PI-AUTH-BUTTERCUP"
case "$MODE" in
  dry-run)
    cat <<EOF
Mimibook Pi runtime identity plan
  encrypted manifest: $MANIFEST
  source: $AUTH_SOURCE (only the minimax entry)
  target: $HOST:/var/lib/mimibook/pi-agent/auth.json
  owner/mode: mimibook:mimibook 0600
No secret was read or transferred.
EOF
    exit 0 ;;
  prepare|apply) [[ "$CONFIRMATION" == "$CONFIRM" ]] || { echo "confirmation must be $CONFIRM" >&2; exit 2; } ;;
  *) echo "Usage: $0 [dry-run|prepare|apply] [confirmation]" >&2; exit 2 ;;
esac
[[ "$(stat -f '%Lp' "$AUTH_SOURCE")" == 600 ]] || { echo "Pi auth source must be mode 0600" >&2; exit 1; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT; chmod 700 "$tmp"
if [[ "$MODE" == prepare ]]; then
  jq -e '.minimax|type=="object"' "$AUTH_SOURCE" >/dev/null
  jq -c '.minimax' "$AUTH_SOURCE" > "$tmp/minimax.json"
  sops set --value-file "$MANIFEST" '["mimibook_pi"]["minimax_auth"]' "$tmp/minimax.json" >/dev/null
  sops -d "$MANIFEST" >/dev/null
  echo "Encrypted Mimibook Pi identity prepared."
  exit 0
fi
sops -d --output-type json "$MANIFEST" > "$tmp/secrets.json"
jq -e '.mimibook_pi.minimax_auth|type=="object"' "$tmp/secrets.json" >/dev/null
jq -n --slurpfile s "$tmp/secrets.json" '{minimax:$s[0].mimibook_pi.minimax_auth}' > "$tmp/auth.json"
chmod 600 "$tmp/auth.json"
tar -C "$tmp" -czf - auth.json | tailscale ssh "$HOST" 'set -euo pipefail; tmp=$(mktemp -d); trap '\''rm -rf "$tmp"'\'' EXIT; tar -xzf - -C "$tmp"; install -d -o mimibook -g mimibook -m 0700 /var/lib/mimibook/pi-agent; install -m 0600 -o mimibook -g mimibook "$tmp/auth.json" /var/lib/mimibook/pi-agent/auth.json'
echo "Mimibook Pi runtime identity applied without restarting services."
