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
ssh "root@${DAISY_HOST}" "pct exec ${CTID} -- bash -lc 'export DEBIAN_FRONTEND=noninteractive; apt-get update -qq; apt-get install -y ca-certificates curl jq podman rclone restic'"
# shellcheck disable=SC2029 # CTID is intentionally expanded locally.
ssh "root@${DAISY_HOST}" "pct exec ${CTID} -- mkdir -p /opt/daisy-apps/garage/data /root/.config/rclone /root/.config/restic"
scp "${APP_DIR}/garage.service" "root@${DAISY_HOST}:/tmp/garage.service" >/dev/null
scp "${APP_DIR}/check.sh" "root@${DAISY_HOST}:/tmp/garage-check.sh" >/dev/null
# shellcheck disable=SC2029 # CTID is intentionally expanded locally.
ssh "root@${DAISY_HOST}" "pct push ${CTID} /tmp/garage.service /etc/systemd/system/garage.service && pct push ${CTID} /tmp/garage-check.sh /opt/daisy-apps/garage/check.sh && rm -f /tmp/garage.service /tmp/garage-check.sh && pct exec ${CTID} -- chmod +x /opt/daisy-apps/garage/check.sh && pct exec ${CTID} -- systemctl daemon-reload"

echo "Garage CT bootstrap complete. Render secrets explicitly, restore data when required, then start/check Garage."
