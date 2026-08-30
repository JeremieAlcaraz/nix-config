#!/usr/bin/env bash
set -euo pipefail

[[ "$(hostname -s)" == jasmine ]] || { echo "unexpected hostname: $(hostname -s)" >&2; exit 1; }

if ! id mimirelation >/dev/null 2>&1; then
  useradd --system --user-group --create-home --home-dir /var/lib/mimirelation --shell /usr/sbin/nologin mimirelation
fi

install -d -o mimirelation -g mimirelation -m 0750 \
  /srv/mimirelation \
  /srv/mimirelation/repo \
  /var/cache/mimirelation \
  /var/lib/mimirelation \
  /var/lib/mimirelation/pb_data \
  /var/lib/mimirelation/runtime

printf 'Jasmine MimiRelation host boundary prepared; no mirror, runtime, service, data restore, or publication was applied.\n'
