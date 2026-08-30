#!/usr/bin/env bash
set -euo pipefail

[[ "$(hostname -s)" == jasmine ]] || { echo "unexpected hostname: $(hostname -s)" >&2; exit 1; }
id mimirelation >/dev/null 2>&1 || { echo "missing runtime user: mimirelation" >&2; exit 1; }
systemctl is-active --quiet ssh || { echo "ssh.service is not active" >&2; exit 1; }
systemctl is-active --quiet tailscaled || { echo "tailscaled.service is not active" >&2; exit 1; }
tailscale status --self >/dev/null
failed_units="$(systemctl --failed --no-legend --plain)"
[[ -z "$failed_units" ]] || { printf 'failed systemd units:\n%s\n' "$failed_units" >&2; exit 1; }

for specification in \
  /srv/mimirelation:750 \
  /srv/mimirelation/repo:750 \
  /var/cache/mimirelation:750 \
  /var/lib/mimirelation:750 \
  /var/lib/mimirelation/pb_data:750 \
  /var/lib/mimirelation/runtime:750; do
  directory="${specification%:*}"
  expected_mode="${specification##*:}"
  [[ -d "$directory" ]] || { echo "missing directory: $directory" >&2; exit 1; }
  [[ "$(stat -c '%U:%G' "$directory")" == mimirelation:mimirelation ]] || {
    echo "unexpected ownership: $directory" >&2
    exit 1
  }
  [[ "$(stat -c '%a' "$directory")" == "$expected_mode" ]] || {
    echo "unexpected mode: $directory" >&2
    exit 1
  }
done

if systemctl list-unit-files --no-legend mimirelation.service 2>/dev/null | grep -q '^mimirelation.service'; then
  echo "MimiRelation runtime unit is already present; runtime validation belongs to infra #732." >&2
fi

printf 'Jasmine MimiRelation host boundary check OK; mirror/runtime/data restore/publication remain separate.\n'
