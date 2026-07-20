#!/usr/bin/env bash
set -euo pipefail

PORT="${INSPIRATION_PORT:-3005}"
URL="http://127.0.0.1:${PORT}/"
HEALTH_URL="http://127.0.0.1:${PORT}/api/health"

if ! systemctl is-active --quiet inspiration.service; then
  echo "inspiration.service is not active" >&2
  systemctl status inspiration.service --no-pager -l >&2 || true
  exit 1
fi

echo "Checking Inspiration health endpoint: ${HEALTH_URL}"
health_code="$(curl -s -o /tmp/inspiration-health-check.out -w '%{http_code}' --max-time 10 "${HEALTH_URL}")"
if [[ "${health_code}" != "200" ]]; then
  echo "Unexpected health HTTP status: ${health_code}" >&2
  head -40 /tmp/inspiration-health-check.out >&2 || true
  exit 1
fi

echo "Checking Inspiration local endpoint: ${URL}"
code="$(curl -s -o /tmp/inspiration-check.out -w '%{http_code}' --max-time 10 "${URL}")"
if [[ "${code}" != "200" ]]; then
  echo "Unexpected HTTP status: ${code}" >&2
  head -40 /tmp/inspiration-check.out >&2 || true
  exit 1
fi

if command -v podman >/dev/null 2>&1 && podman ps --format '{{.Names}}' 2>/dev/null | grep -qx 'inspiration-app'; then
  echo "Unexpected running Podman container: inspiration-app" >&2
  exit 1
fi

if ! pgrep -af 'tsx server/prod.ts' >/dev/null; then
  echo "Inspiration native Node process not found" >&2
  exit 1
fi

echo "OK: Inspiration native runtime returned health=${health_code} root=${code}"
