#!/usr/bin/env bash
set -euo pipefail

[[ "$(id -u)" == 0 ]] || { echo "prepare-mirror must run as root on Jonquil" >&2; exit 1; }
[[ "$(hostname -s)" == jonquil ]] || { echo "unexpected hostname: $(hostname -s)" >&2; exit 1; }

if ! getent group mimijob >/dev/null; then
  groupadd --system mimijob
fi
if ! id mimijob >/dev/null 2>&1; then
  useradd --system --gid mimijob --home-dir /srv/mimijob --shell /usr/sbin/nologin mimijob
fi

[[ "$(id -gn mimijob)" == mimijob ]] || { echo "mimijob user has an unexpected primary group" >&2; exit 1; }
IFS=: read -r _ _ _ _ _ home shell < <(getent passwd mimijob)
[[ "$home" == /srv/mimijob && "$shell" == /usr/sbin/nologin ]] || {
  echo "mimijob user has an unexpected home or shell" >&2
  exit 1
}

install -d -m 0755 -o mimijob -g mimijob \
  /srv/mimijob \
  /srv/mimijob/repo \
  /var/cache/mimijob \
  /var/lib/mimijob

[[ "$(stat -c '%U:%G:%a' /srv/mimijob/repo)" == mimijob:mimijob:755 ]] || {
  echo "unsafe Mimijob mirror ownership or mode" >&2
  exit 1
}
printf 'Mimijob mirror prerequisites converged at /srv/mimijob/repo\n'
