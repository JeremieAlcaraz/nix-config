#!/usr/bin/env bash
set -euo pipefail

STAGE="${1:?staging directory required}"
for file in mimimacro mimimacro.service runtime.env check-runtime.sh check-continuity.sh prepare-backup.sh state-bundle.py consumers.json; do
  [[ -f "$STAGE/$file" ]] || { echo "missing staged file: $file" >&2; exit 1; }
done
for file in bienici-basic.json seloger-basic.json bienici-basic.mimihome.json seloger-basic.mimihome.json; do
  [[ -f "$STAGE/$file" ]] || { echo "missing staged recipe or binding: $file" >&2; exit 1; }
done
[[ -s /etc/mimimacro/api-token ]] || { echo 'install the MimiMacro API token before applying the runtime' >&2; exit 1; }
[[ "$(stat -c '%U:%G:%a' /etc/mimimacro/api-token)" == root:root:600 ]] || { echo 'unsafe MimiMacro API token permissions' >&2; exit 1; }

if ! id -u mimimacro >/dev/null 2>&1; then
  useradd --system --home-dir /var/lib/mimimacro --create-home --shell /usr/sbin/nologin mimimacro
fi
install -d -m 0755 -o root -g root /opt/mimimacro /opt/mimimacro/bin /opt/mimimacro/ops /etc/mimimacro
install -d -m 0700 -o mimimacro -g mimimacro /var/lib/mimimacro /var/lib/mimimacro/recipes /var/lib/mimimacro/bindings /var/lib/mimimacro/destinations

was_active=0
if systemctl is-active --quiet mimimacro.service; then
  was_active=1
  systemctl stop mimimacro.service
fi
# shellcheck disable=SC2329 # Invoked indirectly by the ERR trap.
restart_on_error() { [[ "$was_active" == 0 ]] || systemctl start mimimacro.service || true; }
trap restart_on_error ERR

install -m 0755 -o root -g root "$STAGE/mimimacro" /opt/mimimacro/bin/mimimacro
install -m 0755 -o root -g root "$STAGE/check-runtime.sh" /opt/mimimacro/ops/check-runtime.sh
install -m 0755 -o root -g root "$STAGE/check-continuity.sh" /opt/mimimacro/ops/check-continuity.sh
install -m 0755 -o root -g root "$STAGE/prepare-backup.sh" /opt/mimimacro/ops/prepare-backup.sh
install -m 0755 -o root -g root "$STAGE/state-bundle.py" /opt/mimimacro/ops/state-bundle.py
install -m 0644 -o root -g root "$STAGE/runtime.env" /etc/mimimacro/runtime.env
install -m 0644 -o root -g root "$STAGE/mimimacro.service" /etc/systemd/system/mimimacro.service
install -m 0600 -o mimimacro -g mimimacro "$STAGE/consumers.json" /var/lib/mimimacro/consumers.json
install -m 0600 -o mimimacro -g mimimacro "$STAGE/bienici-basic.json" /var/lib/mimimacro/recipes/bienici-basic.json
install -m 0600 -o mimimacro -g mimimacro "$STAGE/seloger-basic.json" /var/lib/mimimacro/recipes/seloger-basic.json
install -m 0600 -o mimimacro -g mimimacro "$STAGE/bienici-basic.mimihome.json" /var/lib/mimimacro/bindings/bienici-basic.mimihome.json
install -m 0600 -o mimimacro -g mimimacro "$STAGE/seloger-basic.mimihome.json" /var/lib/mimimacro/bindings/seloger-basic.mimihome.json

systemctl daemon-reload
systemctl enable --now mimimacro.service
trap - ERR
for _ in $(seq 1 30); do
  if curl -fsS --max-time 2 http://127.0.0.1:7331/health >/dev/null 2>&1; then
    /opt/mimimacro/ops/check-runtime.sh
    exit 0
  fi
  sleep 1
done
journalctl -u mimimacro.service -n 120 --no-pager >&2
exit 1
