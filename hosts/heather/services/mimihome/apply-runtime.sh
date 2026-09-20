#!/usr/bin/env bash
set -euo pipefail

STAGE="${1:?staging directory required}"
[[ "$(id -u)" == 0 && -d "$STAGE" ]] || { echo "apply-runtime must run as root with a staging directory" >&2; exit 1; }
for file in runtime-versions.conf runtime.env.template npmrc.public models.json settings.json install-runtime.sh check-runtime.sh mimihome.service; do
  [[ -f "$STAGE/$file" ]] || { echo "missing staged runtime file: $file" >&2; exit 1; }
done

install -d -m 0755 -o root -g root /opt/infra/mimihome /etc/mimihome
install -m 0644 "$STAGE/runtime-versions.conf" "$STAGE/npmrc.public" "$STAGE/mimihome.service" /opt/infra/mimihome/
install -m 0755 "$STAGE/install-runtime.sh" "$STAGE/check-runtime.sh" /opt/infra/mimihome/
install -m 0644 "$STAGE/runtime.env.template" /etc/mimihome/runtime.env
install -d -m 0700 -o mimihome -g mimihome /var/lib/mimihome/agent
install -m 0600 -o mimihome -g mimihome "$STAGE/models.json" "$STAGE/settings.json" /var/lib/mimihome/agent/

durable_auth=/var/lib/mimihome/agent/auth.json
if [[ -e "$durable_auth" || -L "$durable_auth" ]]; then
  [[ -f "$durable_auth" && ! -L "$durable_auth" ]] || { echo "refusing unsafe persistent agent auth path" >&2; exit 1; }
  [[ "$(stat -c '%U:%G:%a' "$durable_auth")" == mimihome:mimihome:600 ]] || { echo "refusing unexpected persistent agent auth ownership or mode" >&2; exit 1; }
  python3 - "$durable_auth" <<'PY'
import json
import sys
from pathlib import Path

value = json.loads(Path(sys.argv[1]).read_text())
if value != {}:
    raise SystemExit("refusing to quarantine non-empty persistent agent auth")
PY
  quarantine="/var/lib/mimihome/runtime-quarantine/$(date -u +%Y%m%dT%H%M%SZ)-$$"
  install -d -m 0700 -o root -g root "$quarantine"
  mv "$durable_auth" "$quarantine/generated-empty-auth.json"
  chown root:root "$quarantine/generated-empty-auth.json"
  chmod 0600 "$quarantine/generated-empty-auth.json"
  printf 'Quarantined verified-empty generated agent auth at %s\n' "$quarantine/generated-empty-auth.json"
fi

/opt/infra/mimihome/install-runtime.sh
install -m 0644 /opt/infra/mimihome/mimihome.service /etc/systemd/system/mimihome.service
systemctl daemon-reload
systemctl enable mimihome.service
systemctl restart mimihome.service
