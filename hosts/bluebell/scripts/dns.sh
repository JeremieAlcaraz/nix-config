#!/usr/bin/env bash
# DNS Tailscale de Bluebell face à DHCP : plan et check en lecture seule, apply idempotent sans redémarrage.
# shellcheck disable=SC2016 # les variables distantes sont évaluées sur Bluebell
set -euo pipefail
MODE="${1:-plan}"
case "$MODE" in plan|check|apply|simulate) ;; *) echo "Usage: dns.sh [plan|check|apply|simulate]" >&2; exit 2 ;; esac
DNS="$(cd "$(dirname "${BASH_SOURCE[0]}")/../dns" && pwd)"
run='bash "$stage/converge.sh" '"$MODE"
[[ "$MODE" != simulate ]] || run='sh "$stage/simulate-renewal.sh" /etc/dhcp/dhclient-enter-hooks.d && echo "simulated renewal: Tailscale DNS kept"'
COPYFILE_DISABLE=1 tar --no-xattrs -C "$DNS" -cf - converge.sh dhclient.conf keep-tailscale-dns simulate-renewal.sh |
  tailscale ssh root@bluebell 'set -euo pipefail; stage=$(mktemp -d); trap '\''rm -rf "$stage"'\'' EXIT; tar -C "$stage" -xf -; '"$run"
