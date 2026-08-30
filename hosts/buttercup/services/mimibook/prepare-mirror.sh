#!/usr/bin/env bash
set -euo pipefail

[[ "$(id -u)" == 0 ]] || { echo "prepare-mirror must run as root on Buttercup" >&2; exit 1; }

if ! getent group mimibook >/dev/null; then
  groupadd --system mimibook
fi
if ! id mimibook >/dev/null 2>&1; then
  useradd --system --gid mimibook --home-dir /srv/mimibook --shell /usr/sbin/nologin mimibook
fi

[[ "$(id -gn mimibook)" == mimibook ]] || { echo "mimibook user has an unexpected primary group" >&2; exit 1; }
IFS=: read -r _ _ _ _ _ home shell < <(getent passwd mimibook)
[[ "$home" == /srv/mimibook && "$shell" == /usr/sbin/nologin ]] || {
  echo "mimibook user has an unexpected home or shell" >&2
  exit 1
}

install -d -m 0755 -o mimibook -g mimibook \
  /srv/mimibook \
  /srv/mimibook/repo \
  /var/cache/mimibook \
  /var/lib/mimibook

[[ "$(stat -c '%U:%G:%a' /srv/mimibook/repo)" == mimibook:mimibook:755 ]] || {
  echo "unsafe Mimibook mirror ownership or mode" >&2
  exit 1
}
printf 'Mimibook mirror prerequisites converged at /srv/mimibook/repo\n'
