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

/opt/infra/mimihome/install-runtime.sh
install -m 0644 /opt/infra/mimihome/mimihome.service /etc/systemd/system/mimihome.service
systemctl daemon-reload
systemctl enable mimihome.service
systemctl restart mimihome.service
