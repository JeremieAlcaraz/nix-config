#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
case "$MODE" in dry-run|apply) ;; *) echo "Usage: garage-bootstrap.sh [dry-run|apply]" >&2; exit 2 ;; esac
DAISY_HOST="${DAISY_HOST:-daisy}"
CTID="${GARAGE_CTID:-120}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
APP_DIR="$("$ROOT/hosts/daisy/scripts/resolve-app-dir.sh" garage lotus)"

cat <<EOF
Garage bootstrap plan
  Proxmox host: $DAISY_HOST
  CTID:         $CTID
  declaration:  $APP_DIR
  runtime:      Podman exception
EOF
if [[ "$MODE" == dry-run ]]; then
  echo "DRY RUN: no SSH, package, file, systemd or runtime mutation was performed."
  exit 0
fi

# shellcheck disable=SC2029 # CTID is intentionally expanded locally.
ssh "root@${DAISY_HOST}" "pct exec ${CTID} -- bash -lc 'export DEBIAN_FRONTEND=noninteractive; apt-get update -qq; apt-get install -y ca-certificates curl jq podman rclone restic python3 python3-venv imagemagick'"
# shellcheck disable=SC2029 # CTID is intentionally expanded locally.
ssh "root@${DAISY_HOST}" "pct exec ${CTID} -- mkdir -p /opt/daisy-apps/garage/data /root/.config/rclone /root/.config/restic"
scp "${APP_DIR}/garage.service" "root@${DAISY_HOST}:/tmp/garage.service" >/dev/null
scp "${APP_DIR}/garage-thumbnail-worker.service" "root@${DAISY_HOST}:/tmp/garage-thumbnail-worker.service" >/dev/null
scp "${APP_DIR}/check.sh" "root@${DAISY_HOST}:/tmp/garage-check.sh" >/dev/null
scp "${APP_DIR}/thumbnail-worker/worker.py" "root@${DAISY_HOST}:/tmp/garage-thumbnail-worker.py" >/dev/null
scp "${APP_DIR}/thumbnail-worker/requirements.txt" "root@${DAISY_HOST}:/tmp/garage-thumbnail-worker-requirements.txt" >/dev/null
# shellcheck disable=SC2029 # CTID is intentionally expanded locally.
ssh "root@${DAISY_HOST}" "pct exec ${CTID} -- mkdir -p /opt/daisy-apps/garage/thumbnail-worker && pct push ${CTID} /tmp/garage.service /etc/systemd/system/garage.service && pct push ${CTID} /tmp/garage-thumbnail-worker.service /etc/systemd/system/garage-thumbnail-worker.service && pct push ${CTID} /tmp/garage-check.sh /opt/daisy-apps/garage/check.sh && pct push ${CTID} /tmp/garage-thumbnail-worker.py /opt/daisy-apps/garage/thumbnail-worker/worker.py && pct push ${CTID} /tmp/garage-thumbnail-worker-requirements.txt /opt/daisy-apps/garage/thumbnail-worker/requirements.txt && rm -f /tmp/garage.service /tmp/garage-thumbnail-worker.service /tmp/garage-check.sh /tmp/garage-thumbnail-worker.py /tmp/garage-thumbnail-worker-requirements.txt && pct exec ${CTID} -- chmod +x /opt/daisy-apps/garage/check.sh /opt/daisy-apps/garage/thumbnail-worker/worker.py && pct exec ${CTID} -- bash -lc 'python3 -m venv /opt/daisy-apps/garage/thumbnail-worker-venv && /opt/daisy-apps/garage/thumbnail-worker-venv/bin/pip install --disable-pip-version-check -q -r /opt/daisy-apps/garage/thumbnail-worker/requirements.txt' && pct exec ${CTID} -- systemctl daemon-reload"

echo "Garage CT bootstrap complete. Render secrets explicitly, restore data when required, then start/check Garage."
