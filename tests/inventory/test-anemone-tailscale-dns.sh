#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$ROOT/hosts/anemone/scripts/configure-tailscale-dns.sh"
PREFLIGHT="$ROOT/hosts/anemone/services/pi-telegram-channel/preflight.sh"
CHECK="$ROOT/hosts/anemone/services/pi-telegram-channel/check.sh"
RUNBOOK="$ROOT/hosts/anemone/runbook.md"
JUSTFILE="$ROOT/justfile"

for file in "$SCRIPT" "$PREFLIGHT" "$CHECK"; do bash -n "$file"; done
[[ -x "$SCRIPT" ]]
"$SCRIPT" dry-run | grep -q 'No package, resolver, network or service mutation was performed.'
if "$SCRIPT" apply WRONG >/dev/null 2>&1; then
  echo 'MagicDNS convergence accepted an invalid confirmation' >&2
  exit 1
fi

grep -q 'apt-get install -y --no-install-recommends resolvconf' "$SCRIPT"
grep -q 'resolvconf --enable-updates' "$SCRIPT"
grep -q 'restart_required=0' "$SCRIPT"
grep -q 'if.*restart_required.*0' "$SCRIPT"
grep -q 'touch /etc/.pve-ignore.resolv.conf' "$SCRIPT"
grep -q 'systemd-run --unit=anemone-tailscale-dns-converge' "$SCRIPT"
grep -q 'systemctl restart tailscaled.service' "$SCRIPT"
for service in mimifit-pocketbase mimifit-assistant mimifit-web; do
  grep -q "tailscale serve.*svc:.*service\|$service" "$SCRIPT"
done
grep -q 'host.tailnet.example/health' "$SCRIPT"
grep -q 'service advertisements did not recover' "$SCRIPT"
grep -q 'launch_status.*255' "$SCRIPT"
! grep -Eq 'tailscale (up --reset|up .*--reset)' "$SCRIPT"
! grep -Eq '100\.[0-9]+\.[0-9]+\.[0-9]+' "$SCRIPT"
for boundary in mimifit-pocketbase.service mimifit-pi-web.service caddy.service pi-telegram-channel.service; do
  grep -q "$boundary" "$SCRIPT"
done

grep -q 'getent hosts.*model_endpoint' "$PREFLIGHT"
grep -q 'connect-timeout 5 --max-time 10' "$PREFLIGHT"
grep -q 'dpkg-query.*resolvconf' "$CHECK"
grep -q 'api.telegram.org' "$CHECK"
grep -q 'anemone-tailscale-dns' "$JUSTFILE"
grep -q 'dhclient or Proxmox' "$RUNBOOK"
grep -q 'Do not hard-code Clover' "$RUNBOOK"

printf 'anemone MagicDNS tests: managed resolver, Proxmox guard, model readiness and PID boundaries passed\n'
