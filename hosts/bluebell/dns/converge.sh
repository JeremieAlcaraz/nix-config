#!/usr/bin/env bash
# Côté machine : garde le DNS Tailscale malgré les renouvellements DHCP. Deux fichiers sous
# /etc/dhcp, aucun redémarrage. resolv.conf appartient à Tailscale : contrôlé, jamais écrit.
set -euo pipefail
MODE="${1:-plan}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ETC="${DNS_ETC_ROOT:-/etc}" # surchargé par les tests
CONF="$ETC/dhcp/dhclient.conf"
HOOK="$ETC/dhcp/dhclient-enter-hooks.d/keep-tailscale-dns"
case "$MODE" in plan|check|apply) ;; *) echo "Usage: converge.sh [plan|check|apply]" >&2; exit 2 ;; esac
[[ -f "$CONF" && -d "${HOOK%/*}" ]] || { echo "isc-dhcp-client layout not found under $ETC/dhcp" >&2; exit 1; }

drift=()
cmp -s "$HERE/keep-tailscale-dns" "$HOOK" && [[ "$(ls -l "$HOOK")" == -rw-r--r--* ]] || drift+=(hook)
wanted="$(grep '^supersede ' "$HERE/dhclient.conf")"
current="$(grep -E '^[[:space:]]*supersede[[:space:]]+domain-(name-servers|search)[[:space:]]' "$CONF" || true)"
if [[ -z "$current" ]]; then drift+=(dhclient.conf)
elif [[ "$current" != "$wanted" ]]; then echo "conflicting supersede lines in $CONF: review by hand" >&2; exit 1; fi

if [[ "$MODE" == apply ]]; then
  for item in ${drift[@]+"${drift[@]}"}; do
    case "$item" in
      hook) install -m 0644 "$HERE/keep-tailscale-dns" "$HOOK" ;;
      dhclient.conf)
        cp -a "$CONF" "$CONF.before-tailscale-dns"
        { echo; cat "$HERE/dhclient.conf"; } >>"$CONF" ;;
    esac
    echo "installed: $item"
  done
  drift=()
fi
for item in ${drift[@]+"${drift[@]}"}; do echo "drift: $item"; done
resolver=ok
grep -Eq '^nameserver[[:space:]]+100\.100\.100\.100$' "$ETC/resolv.conf" || { resolver=lost; echo "drift: resolv.conf is not Tailscale's" >&2; }
[[ ${#drift[@]} -gt 0 ]] || echo "DNS declaration: conform"
[[ "$MODE" == plan ]] || [[ ${#drift[@]} -eq 0 && "$resolver" == ok ]]
