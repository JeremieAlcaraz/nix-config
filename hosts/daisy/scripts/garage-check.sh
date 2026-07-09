#!/usr/bin/env bash
set -euo pipefail

DAISY_HOST="${DAISY_HOST:-daisy}"
CTID="${GARAGE_CTID:-120}"

ssh "root@${DAISY_HOST}" "pct exec ${CTID} -- /opt/daisy-apps/garage/check.sh"
