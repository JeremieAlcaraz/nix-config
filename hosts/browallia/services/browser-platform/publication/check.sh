#!/usr/bin/env bash
set -euo pipefail

TARGET="${BROWALLIA_TARGET:-jeremie@browallia}"
GUI_URL=https://host.tailnet.example
BROKER_URL=https://host.tailnet.example
DENY_HOST="${BROWSER_BROKER_DENY_HOST:-root@jonquil}"

for command in tailscale curl nc python3; do
  command -v "$command" >/dev/null || { echo "missing command: $command" >&2; exit 127; }
done

tailscale ping -c 1 host.tailnet.example >/dev/null
tailscale ping -c 1 host.tailnet.example >/dev/null

test "$(curl -sS -o /dev/null -w '%{http_code}' "$GUI_URL/")" = 200
curl -fsS "$BROKER_URL/health" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d == {"status":"ok","service":"browser-broker","version":"0.5.0","schemaVersion":5}'
curl -fsS "$BROKER_URL/dashboard" | grep -Fq 'Pause automation'
test "$(curl -sS -o /dev/null -w '%{http_code}' "$BROKER_URL/v1/")" = 401

# CDP must not be reachable on Browallia's tailnet address.
if nc -z -w 3 192.0.2.20 9222; then
  echo 'CDP is unexpectedly reachable over Tailscale.' >&2
  exit 1
fi

# shellcheck disable=SC2016
tailscale ssh "$TARGET" 'set -euo pipefail
  status="$(sudo tailscale serve status --json)"
  python3 -c '\''import json,sys
s=json.load(sys.stdin)["Services"]
assert s["svc:browser"]["Web"]["host.tailnet.example:443"]["Handlers"]["/"]["Proxy"] == "unix:/run/browser-access/proxy.sock"
assert s["svc:browser-broker"]["Web"]["host.tailnet.example:443"]["Handlers"]["/"]["Proxy"] == "http://127.0.0.1:7333"
assert "funnel" not in json.dumps(s).lower()
'\'' <<<"$status"
  ss -ltnH | grep -Eq "127\\.0\\.0\\.1:7333[[:space:]]"
  ss -ltnH | grep -Eq "127\\.0\\.0\\.1:8443[[:space:]]"
  ss -ltnH | grep -Eq "127\\.0\\.0\\.1:9222[[:space:]]"
  ! ss -ltnH | grep -Eq "(0\\.0\\.0\\.0|\\[::\\]):(7333|8443|9222)[[:space:]]"'

"$(git -C "$(dirname "$0")" rev-parse --show-toplevel)/scripts/tailscale/ts-service-smoke-from-host.sh" \
  "$DENY_HOST" "$BROKER_URL/health" deny tailscale-ssh

printf '%s\n' 'Browallia private GUI/Broker publication, TLS, ACL and CDP-boundary checks passed.'
