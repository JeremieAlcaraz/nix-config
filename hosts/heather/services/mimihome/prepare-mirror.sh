#!/usr/bin/env bash
set -euo pipefail

[[ "$(id -u)" == 0 ]] || { echo "prepare-mirror must run as root on Heather" >&2; exit 1; }
[[ "$(hostname -s)" == heather ]] || { echo "unexpected hostname: $(hostname -s)" >&2; exit 1; }

if ! getent group mimihome >/dev/null; then
  groupadd --system mimihome
fi
if ! id mimihome >/dev/null 2>&1; then
  useradd --system --gid mimihome --home-dir /srv/mimihome --shell /usr/sbin/nologin mimihome
fi

[[ "$(id -gn mimihome)" == mimihome ]] || { echo "mimihome user has an unexpected primary group" >&2; exit 1; }
IFS=: read -r _ _ _ _ _ home shell < <(getent passwd mimihome)
[[ "$home" == /srv/mimihome && "$shell" == /usr/sbin/nologin ]] || {
  echo "mimihome user has an unexpected home or shell" >&2
  exit 1
}

install -d -m 0755 -o mimihome -g mimihome \
  /srv/mimihome \
  /srv/mimihome/repo \
  /var/cache/mimihome \
  /var/lib/mimihome

[[ "$(stat -c '%U:%G:%a' /srv/mimihome/repo)" == mimihome:mimihome:755 ]] || {
  echo "unsafe Mimihome mirror ownership or mode" >&2
  exit 1
}
printf 'Mimihome mirror prerequisites converged at /srv/mimihome/repo\n'
