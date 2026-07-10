#!/usr/bin/env bash
set -euo pipefail

PORT="${DASHBOARD_PORT:-7575}"
HEALTH_URL="http://127.0.0.1:${PORT}/api/health/live"
ROOT_URL="http://127.0.0.1:${PORT}/"

echo "Checking Dashboard health endpoint: ${HEALTH_URL}"
health_code="$(curl -s -o /tmp/dashboard-health-check.out -w '%{http_code}' --max-time 10 "${HEALTH_URL}")"
if [[ "${health_code}" != "200" ]]; then
  echo "Unexpected health HTTP status: ${health_code}" >&2
  head -40 /tmp/dashboard-health-check.out >&2 || true
  exit 1
fi

echo "Checking Dashboard root endpoint: ${ROOT_URL}"
root_code="$(curl -s -o /tmp/dashboard-root-check.out -w '%{http_code}' --max-time 10 "${ROOT_URL}")"
case "${root_code}" in
  200|301|302|307|308) ;;
  *)
    echo "Unexpected root HTTP status: ${root_code}" >&2
    head -40 /tmp/dashboard-root-check.out >&2 || true
    exit 1
    ;;
esac

echo "OK: Dashboard returned health=${health_code} root=${root_code}"
