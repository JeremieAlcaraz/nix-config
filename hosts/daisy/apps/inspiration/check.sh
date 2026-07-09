#!/usr/bin/env bash
set -euo pipefail

PORT="${INSPIRATION_PORT:-3005}"
URL="http://127.0.0.1:${PORT}/"

echo "Checking Inspiration local endpoint: ${URL}"
code="$(curl -s -o /tmp/inspiration-check.out -w '%{http_code}' --max-time 10 "${URL}")"
if [[ "${code}" != "200" ]]; then
  echo "Unexpected HTTP status: ${code}" >&2
  head -40 /tmp/inspiration-check.out >&2 || true
  exit 1
fi

echo "OK: Inspiration returned HTTP ${code}"
