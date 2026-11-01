#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../.." && pwd)"
TARGET="${BROWALLIA_TARGET:-jeremie@browallia}"
CONFIRMATION=publish-browallia-browser

case "$MODE" in
  dry-run|apply) ;;
  *) echo "Usage: apply.sh [dry-run|apply]" >&2; exit 2 ;;
esac

cat <<EOF
Browallia private publication plan
  mode:       $MODE
  GUI:        svc:browser -> unix:/run/browser-access/proxy.sock
  GUI access: you@example.com via Caddy; Basic retained upstream
  Broker:     svc:browser-broker -> http://127.0.0.1:7333
  API access: Marigold 192.0.2.20 and Petunia 192.0.2.20 plus bearer auth
  CDP:        remains loopback-only on 127.0.0.1:9222
  Funnel:     forbidden
EOF

"$ROOT/scripts/tailscale/ts-policy-sync.py"
[[ "$MODE" == apply ]] || exit 0
[[ "${BROWALLIA_CONFIRM:-}" == "$CONFIRMATION" ]] || {
  echo "Refusing apply: set BROWALLIA_CONFIRM=$CONFIRMATION after reviewing the plan." >&2
  exit 1
}

tailscale ssh "$TARGET" 'curl -ksS -o /dev/null -w "%{http_code}\n" https://127.0.0.1:8443/ | grep -qx 401'
tailscale ssh "$TARGET" 'curl -fsS http://127.0.0.1:7333/health >/dev/null'

(
  cd "$ROOT"
  just ts-service-add browser "$TARGET" /run/browser-access/proxy.sock tag:newmachine unix tailscale-ssh
  just ts-service-add browser-broker "$TARGET" 7333 tag:newmachine http tailscale-ssh
)

printf '%s\n' 'Browallia private GUI and Broker publication converged.'
