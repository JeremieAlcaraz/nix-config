#!/bin/sh
# Rejoue l'écriture DNS d'un renouvellement DHCP sur une copie de resolv.conf, avec le vrai
# dhclient-script et les hooks du dossier donné. Ne touche ni au bail, ni au réseau, ni à /etc.
# Usage : simulate-renewal.sh HOOK_DIR [DHCLIENT_SCRIPT] ; 0 = copie intacte, 1 = copie écrasée.
set -eu
hooks=$1
script=${2:-/sbin/dhclient-script}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
printf 'nameserver 192.0.2.20\n' >"$work/resolv.conf"
cp "$work/resolv.conf" "$work/before"
last=$(grep -n '^run_hookdir /etc/dhcp/dhclient-enter-hooks.d' "$script" | cut -d: -f1)
[ -n "$last" ] || { echo "unsupported dhclient-script" >&2; exit 2; }
# Seulement les fonctions et les hooks d'entrée : tout ce qui agit sur le réseau vient après.
sed -n "1,${last}p" "$script" | sed -e "s#/etc/resolv.conf#$work/resolv.conf#g" \
  -e 's#^run_hook /etc/dhcp/dhclient-enter-hooks$#:#' -e "s#^run_hookdir .*#run_hookdir $hooks#" >"$work/script"
echo make_resolv_conf >>"$work/script"
env -i PATH="$PATH" reason=RENEW interface=eth0 new_domain_name=lan \
  new_domain_name_servers=192.0.2.10 sh "$work/script" || exit 2
cmp -s "$work/before" "$work/resolv.conf"
