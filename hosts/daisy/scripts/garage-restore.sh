#!/usr/bin/env bash
set -euo pipefail

DAISY_HOST="${DAISY_HOST:-daisy}"
CTID="${GARAGE_CTID:-120}"
MODE="${1:-dry-run}"

if [[ "${MODE}" != "apply" ]]; then
  cat <<EOF
DRY RUN: would restore latest Garage snapshot from rclone:gdrive_capsule:garage into CT ${CTID} on ${DAISY_HOST}.

Apply with:
  just daisy-garage-restore apply

This overwrites /opt/daisy-apps/garage/data inside the Garage CT.
EOF
  ssh "root@${DAISY_HOST}" "pct exec ${CTID} -- bash -lc 'export RESTIC_PASSWORD_FILE=/root/.config/restic/password; restic snapshots --no-lock --repo rclone:gdrive_capsule:garage --compact | tail -8'"
  exit 0
fi

ssh "root@${DAISY_HOST}" "pct exec ${CTID} -- bash -lc 'set -euo pipefail; export RESTIC_PASSWORD_FILE=/root/.config/restic/password; systemctl stop garage.service 2>/dev/null || true; rm -rf /tmp/garage-restore; mkdir -p /tmp/garage-restore; restic restore latest --repo rclone:gdrive_capsule:garage --target /tmp/garage-restore; src=\$(find /tmp/garage-restore -type d -path \"*/root/apps/garage/data\" | head -n1); test -n \"\$src\"; mkdir -p /opt/daisy-apps/garage/data; find /opt/daisy-apps/garage/data -mindepth 1 -delete; cp -a \"\$src/.\" /opt/daisy-apps/garage/data/; systemctl start garage.service; sleep 5; /opt/daisy-apps/garage/check.sh'"
