#!/usr/bin/env bash
# Read-only : identité Proxmox/Tailscale, puis (smoke) Caddy, liens directs d'Atlas et carte des parcours.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
mode=${1:-base}
[[ $# -le 1 && ( $mode == base || $mode == smoke ) ]] || exit 2
"$HERE/provision.sh" check
if [[ "$mode" == smoke ]]; then
  # shellcheck disable=SC2016
  tailscale ssh root@gentian 'set -euo pipefail
    test "$(hostname -s)" = gentian
    systemctl is-active --quiet caddy
    test -L /srv/atlas/current && test -f /srv/atlas/current/index.html
    for path in / /tools/pi /hosts/daisy/anemone; do
      code=$(curl -s -o /dev/null -w "%{http_code}" "http://127.0.0.1$path")
      test "$code" = 200 || { echo "GET $path -> $code" >&2; exit 1; }
    done
    test -L /srv/journey-map/current && test -f /srv/journey-map/current/index.html
    code=$(curl -s -o /dev/null -w "%{http_code}" http://127.0.0.1:8080/)
    test "$code" = 200 || { echo "GET :8080/ -> $code" >&2; exit 1; }
    code=$(curl -s -o /dev/null -w "%{http_code}" http://127.0.0.1:8080/captures/absente.jpg)
    test "$code" = 404 || { echo "GET :8080/captures/absente.jpg -> $code" >&2; exit 1; }
    test "$(stat -c %U /srv/journey-map)" = parcours
    test "$(stat -c %U /srv/atlas)" = root
    test "$(id -nG parcours)" = parcours
    test "$(stat -c "%U %a" /usr/local/bin/parcours-deploy)" = "root 755"
    test "$(getent passwd parcours | cut -d: -f7)" = /usr/sbin/nologin
    parcours-deploy list | grep -q "en ligne"
    test -z "$(systemctl --failed --no-legend)"
    echo "gentian: caddy active, Atlas served from $(readlink /srv/atlas/current), journey map from $(readlink /srv/journey-map/current)"'
fi
