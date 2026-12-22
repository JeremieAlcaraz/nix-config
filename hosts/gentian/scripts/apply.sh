#!/usr/bin/env bash
# Converge gentian : Caddy statique pour Infra Atlas. Aucune donnée, aucun secret.
set -euo pipefail
export COPYFILE_DISABLE=1
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SOURCE="$HERE/../services/atlas"
case "${1:-dry-run}" in
  dry-run)
    printf '%s\n' 'gentian dry-run: on the existing CT only, install Debian caddy, curl and rsync, create /srv/atlas/releases with a bootstrap page if no release exists, install services/atlas/Caddyfile after caddy validate, then enable and reload caddy. Existing releases and the current link are never replaced. No remote connection.'
    exit 0 ;;
  apply) [[ $# == 1 ]] || exit 2 ;;
  *) printf 'Usage: %s [dry-run|apply]\n' "$0" >&2; exit 2 ;;
esac
"$HERE/provision.sh" check
# shellcheck disable=SC2016
remote='set -euo pipefail
  test "$(hostname -s)" = gentian
  umask 022
  tmp=$(mktemp -d)
  trap "rm -rf -- \"$tmp\"" EXIT
  tar -xf - -C "$tmp" -- Caddyfile bootstrap.html
  export DEBIAN_FRONTEND=noninteractive
  apt-get update
  apt-get install -y --no-install-recommends caddy curl rsync
  install -d -o root -g root -m 0755 /srv/atlas /srv/atlas/releases
  if [ ! -e /srv/atlas/current ]; then
    install -d -o root -g root -m 0755 /srv/atlas/releases/bootstrap
    install -o root -g root -m 0644 "$tmp/bootstrap.html" /srv/atlas/releases/bootstrap/index.html
    ln -sfn releases/bootstrap /srv/atlas/current
  fi
  caddy validate --config "$tmp/Caddyfile" --adapter caddyfile
  install -o root -g root -m 0644 "$tmp/Caddyfile" /etc/caddy/Caddyfile
  systemctl enable caddy
  if systemctl is-active --quiet caddy; then systemctl reload caddy; else systemctl start caddy; fi'
tar -C "$SOURCE" -cf - Caddyfile bootstrap.html | tailscale ssh root@gentian "$remote"
"$HERE/check.sh" smoke
