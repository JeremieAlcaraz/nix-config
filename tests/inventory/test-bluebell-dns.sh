#!/usr/bin/env bash
# Hors ligne : convergence DNS de Bluebell dans un faux /etc, et simulation d'un renouvellement DHCP.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DNS="$ROOT/hosts/bluebell/dns"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
for f in "$DNS"/*.sh "$ROOT/hosts/bluebell/scripts/dns.sh"; do bash -n "$f"; [[ -x "$f" ]] || fail "not executable: $f"; done
sh -n "$DNS/keep-tailscale-dns"
grep -Fq 'scripts/dns.sh" apply' "$ROOT/hosts/bluebell/scripts/apply.sh" || fail "apply.sh skips DNS"
grep -Fq 'scripts/dns.sh" check' "$ROOT/hosts/bluebell/scripts/check.sh" || fail "check.sh skips DNS"
if grep -REq 'systemctl|service |dhclient -|ifdown|ifup' "$DNS" "$ROOT/hosts/bluebell/scripts/dns.sh"; then fail "DNS convergence must not restart anything"; fi

mkdir -p "$T/etc/dhcp/dhclient-enter-hooks.d"
hook="$T/etc/dhcp/dhclient-enter-hooks.d/keep-tailscale-dns"
echo 'request subnet-mask;' >"$T/etc/dhcp/dhclient.conf"
echo 'nameserver 192.0.2.20' >"$T/etc/resolv.conf"
go() { DNS_ETC_ROOT="$T/etc" "$DNS/converge.sh" "$@"; }
go plan | grep -q 'drift: hook' || fail "plan misses the hook"
[[ ! -e "$hook" ]] || fail "plan wrote"
if go check >/dev/null; then fail "check accepts drift"; fi
go apply >/dev/null; go check >/dev/null || fail "check after apply"
cmp -s "$DNS/keep-tailscale-dns" "$hook" || fail "hook content"
sum="$(cat "$T/etc/dhcp/dhclient.conf")"; go apply >/dev/null
[[ "$sum" == "$(cat "$T/etc/dhcp/dhclient.conf")" ]] || fail "apply is not idempotent"
[[ "$(cat "$T/etc/resolv.conf")" == 'nameserver 192.0.2.20' ]] || fail "resolv.conf was written"
echo '# x' >>"$hook"; if go check >/dev/null; then fail "hook drift accepted"; fi; go apply >/dev/null
echo 'nameserver 192.0.2.10' >"$T/etc/resolv.conf"
if go check >/dev/null 2>&1; then fail "lost resolver accepted"; fi
echo 'supersede domain-name-servers 9.9.9.9;' >>"$T/etc/dhcp/dhclient.conf"
if go apply >/dev/null 2>&1; then fail "conflicting supersede accepted"; fi

# dhclient-script réduit à ce que la simulation utilise (forme Debian).
cat >"$T/script" <<'S'
make_resolv_conf() { echo "nameserver $new_domain_name_servers" >/etc/resolv.conf; }
run_hook() { [ ! -f "$1" ] || . "$1"; }
run_hookdir() { for script in "$1"/*; do run_hook "$script"; done; }
run_hook /etc/dhcp/dhclient-enter-hooks
run_hookdir /etc/dhcp/dhclient-enter-hooks.d
S
mkdir "$T/none"
if "$DNS/simulate-renewal.sh" "$T/none" "$T/script"; then fail "simulation misses the overwrite"; fi
"$DNS/simulate-renewal.sh" "${hook%/*}" "$T/script" || fail "hook does not keep the DNS"
echo "Bluebell DNS declaration: OK"
