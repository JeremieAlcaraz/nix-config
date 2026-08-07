#!/usr/bin/env bash
set -euo pipefail

III_BIN="/root/.local/bin/iii"
CONFIG="/opt/daisy-apps/iiiobservability/config.yaml"

systemctl is-active --quiet iiiobservability.service

health_json="$("${III_BIN}" --config "${CONFIG}" trigger engine::health::check --json '{}')"
echo "${health_json}" | jq -e '.status == "healthy"' >/dev/null

# iii worker list renders its table to stderr, not stdout.
"${III_BIN}" --config "${CONFIG}" worker list 2>&1 1>/dev/null | grep -qE '^\s*pi\s+.*running'

echo "OK: iii engine healthy, worker pi running"
