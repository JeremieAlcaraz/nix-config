#!/usr/bin/env bash
set -euo pipefail

DAISY_HOST="${DAISY_HOST:-daisy}"
CTID="${GARAGE_CTID:-120}"
APP_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
APP_DIR="${APP_ROOT}/hosts/daisy/apps/garage"

ssh "root@${DAISY_HOST}" "pct exec ${CTID} -- bash -lc 'export DEBIAN_FRONTEND=noninteractive; apt-get update -qq; apt-get install -y ca-certificates curl jq podman rclone restic'"
ssh "root@${DAISY_HOST}" "pct exec ${CTID} -- mkdir -p /opt/daisy-apps/garage/data /root/.config/rclone /root/.config/restic"
scp "${APP_DIR}/garage.service" "root@${DAISY_HOST}:/tmp/garage.service" >/dev/null
scp "${APP_DIR}/check.sh" "root@${DAISY_HOST}:/tmp/garage-check.sh" >/dev/null
ssh "root@${DAISY_HOST}" "pct push ${CTID} /tmp/garage.service /etc/systemd/system/garage.service && pct push ${CTID} /tmp/garage-check.sh /opt/daisy-apps/garage/check.sh && rm -f /tmp/garage.service /tmp/garage-check.sh && pct exec ${CTID} -- chmod +x /opt/daisy-apps/garage/check.sh && pct exec ${CTID} -- systemctl daemon-reload"

echo "Garage CT bootstrap complete. Next: just daisy-garage-render-secrets, then just daisy-garage-restore apply."
