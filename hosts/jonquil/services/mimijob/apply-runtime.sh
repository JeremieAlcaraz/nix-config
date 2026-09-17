#!/usr/bin/env bash
set -euo pipefail

STAGE="${1:?staging directory required}"
[[ "$(id -u)" == 0 && -d "$STAGE" ]] || { echo "apply-runtime must run as root with a staging directory" >&2; exit 1; }
for file in runtime-versions.conf runtime.env.template npmrc.public models.json settings.json install-runtime.sh check-runtime.sh mimijob.service; do
  [[ -f "$STAGE/$file" ]] || { echo "missing staged runtime file: $file" >&2; exit 1; }
done

install -d -m 0755 -o root -g root /opt/infra/mimijob /etc/mimijob
install -m 0644 "$STAGE/runtime-versions.conf" "$STAGE/npmrc.public" "$STAGE/mimijob.service" /opt/infra/mimijob/
install -m 0755 "$STAGE/install-runtime.sh" "$STAGE/check-runtime.sh" /opt/infra/mimijob/
install -m 0644 "$STAGE/runtime.env.template" /etc/mimijob/runtime.env
install -d -m 0700 -o mimijob -g mimijob /var/lib/mimijob/agent
install -m 0600 -o mimijob -g mimijob "$STAGE/models.json" "$STAGE/settings.json" /var/lib/mimijob/agent/

/opt/infra/mimijob/install-runtime.sh
install -m 0644 /opt/infra/mimijob/mimijob.service /etc/systemd/system/mimijob.service
systemctl daemon-reload
systemctl enable mimijob.service
systemctl restart mimijob.service
