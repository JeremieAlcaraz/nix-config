#!/usr/bin/env bash
# Converge gentian : Caddy statique pour Infra Atlas et la carte des parcours. Aucune donnée, aucun secret.
set -euo pipefail
export COPYFILE_DISABLE=1
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVICES="$HERE/../services"
case "${1:-dry-run}" in
  dry-run)
    printf '%s\n' 'gentian dry-run: on the existing CT only, install Debian caddy, curl and rsync, create /srv/atlas/releases and /srv/journey-map/releases with a bootstrap page if no release exists, install services/atlas/Caddyfile and services/journey-map/journey-map.caddy (/etc/caddy/sites) after caddy validate, then enable and reload caddy. Also create the parcours account (no sudo, owner of /srv/journey-map only), install parcours-deploy. Existing releases and the current link are never replaced. No remote connection.'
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
  tar -xf - -C "$tmp" -- atlas/Caddyfile atlas/bootstrap.html journey-map/journey-map.caddy journey-map/bootstrap.html journey-map/parcours-deploy
  export DEBIAN_FRONTEND=noninteractive
  apt-get update
  apt-get install -y --no-install-recommends caddy curl rsync
  for app in atlas journey-map; do
    [ -d "/srv/$app/releases" ] || install -d -o root -g root -m 0755 "/srv/$app" "/srv/$app/releases"
    if [ ! -e "/srv/$app/current" ]; then
      install -d -o root -g root -m 0755 "/srv/$app/releases/bootstrap"
      install -o root -g root -m 0644 "$tmp/$app/bootstrap.html" "/srv/$app/releases/bootstrap/index.html"
      ln -sfn releases/bootstrap "/srv/$app/current"
    fi
  done
  # Compte sans connexion possible, propriétaire de la carte seulement. parcours-deploy quitte root pour lui.
  getent passwd parcours >/dev/null || useradd --system --user-group --home-dir /nonexistent --no-create-home --shell /usr/sbin/nologin parcours
  # Une seule fois : ensuite, root ne parcourt plus un dossier que ce compte peut modifier.
  if [ "$(stat -c %U /srv/journey-map)" != parcours ]; then chown -hR parcours:parcours /srv/journey-map; fi
  install -o root -g root -m 0755 "$tmp/journey-map/parcours-deploy" /usr/local/bin/parcours-deploy
  # Même arborescence que /etc/caddy : la validation couvre aussi les sites importés.
  install -D -m 0644 "$tmp/atlas/Caddyfile" "$tmp/etc/Caddyfile"
  install -D -m 0644 "$tmp/journey-map/journey-map.caddy" "$tmp/etc/sites/journey-map.caddy"
  caddy validate --config "$tmp/etc/Caddyfile" --adapter caddyfile
  install -d -o root -g root -m 0755 /etc/caddy/sites
  install -o root -g root -m 0644 "$tmp/etc/sites/journey-map.caddy" /etc/caddy/sites/journey-map.caddy
  install -o root -g root -m 0644 "$tmp/etc/Caddyfile" /etc/caddy/Caddyfile
  systemctl enable caddy
  if systemctl is-active --quiet caddy; then systemctl reload caddy; else systemctl start caddy; fi'
tar -C "$SERVICES" -cf - atlas/Caddyfile atlas/bootstrap.html journey-map/journey-map.caddy journey-map/bootstrap.html journey-map/parcours-deploy | tailscale ssh root@gentian "$remote"
"$HERE/check.sh" smoke
