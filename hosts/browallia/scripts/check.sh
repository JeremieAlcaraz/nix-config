#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
TARGET="${BROWALLIA_TARGET:-jeremie@browallia}"
DNS_NAME=host.tailnet.example

for command in tailscale nc python3; do
  command -v "$command" >/dev/null || { echo "missing command: $command" >&2; exit 127; }
done

if command -v dig >/dev/null; then
  ip="$(dig +short @192.0.2.20 "$DNS_NAME" A | head -n1)"
else
  ip="$(python3 -c 'import socket; print(socket.gethostbyname("host.tailnet.example"))')"
fi
[[ "$ip" =~ ^100\. ]] || { echo "invalid or missing Browallia Tailscale IPv4: ${ip:-none}" >&2; exit 1; }

tailscale ping -c 1 "$ip" >/dev/null
nc -z -w 5 "$ip" 22

device_json="$(python3 "$ROOT/scripts/tailscale/ts-device-find.py" --hostname browallia)"
device_id="$(python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])' <<<"$device_json")"
configuration="$(python3 "$ROOT/scripts/tailscale/ts-device-configure.py" \
  --device-id "$device_id" \
  --expect-hostname browallia \
  --name browallia \
  --tag tag:newmachine \
  --disable-key-expiry)"
grep -q '"before_key_expiry_disabled": true' <<<"$configuration"
grep -q '"tag:newmachine"' <<<"$configuration"

# Every expansion in this single-quoted block belongs to the remote shell.
# shellcheck disable=SC2016
tailscale ssh "$TARGET" 'set -euo pipefail
  test "$(hostname)" = browallia
  test "$(. /etc/os-release; printf %s "$VERSION_ID")" = 12
  test -f /var/lib/cloud/browallia-ready
  systemctl is-active --quiet ssh qemu-guest-agent tailscaled
  getent passwd browser-broker >/dev/null
  test "$(getent passwd browser-broker | cut -d: -f7)" = /usr/sbin/nologin
  sudo test -d /var/lib/browser-broker
  sudo test -d /var/lib/browser-platform/profiles/scraping
  if getent passwd browser >/dev/null; then
    test "$(sudo stat -c %U:%G /var/lib/browser-platform/profiles/scraping)" = browser:browser-platform
  else
    test "$(sudo stat -c %U:%G /var/lib/browser-platform/profiles/scraping)" = browser-broker:browser-broker
  fi
  test "$(tailscale status --json | python3 -c '\''import json,sys; s=json.load(sys.stdin); assert s["BackendState"]=="Running"; assert s["Self"]["DNSName"]=="host.tailnet.example."; assert s["Self"].get("Tags")==["tag:newmachine"]; assert s["Self"].get("KeyExpiry") is None; print("ok")'\'')" = ok
  root_bytes="$(df -B1 --output=size / | tail -n1 | tr -d " ")"
  test "$root_bytes" -ge 64000000000
  test -z "$(systemctl --failed --no-legend --plain)"'

printf 'Browallia base checks passed (Tailscale IPv4 %s, device ID %s).\n' "$ip" "$device_id"
