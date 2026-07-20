#!/usr/bin/env bash
set -euo pipefail

PORT="${IMAGIA_PORT:-3006}"
HEALTH_URL="http://127.0.0.1:${PORT}/api/health"
ROOT_URL="http://127.0.0.1:${PORT}/"

if ! systemctl is-active --quiet imagia.service; then
  echo "imagia.service is not active" >&2
  systemctl status imagia.service --no-pager -l >&2 || true
  exit 1
fi

echo "Checking Imagia health endpoint: ${HEALTH_URL}"
health_code="$(curl -s -o /tmp/imagia-health-check.out -w '%{http_code}' --max-time 10 "${HEALTH_URL}")"
if [[ "${health_code}" != "200" ]]; then
  echo "Unexpected health HTTP status: ${health_code}" >&2
  head -40 /tmp/imagia-health-check.out >&2 || true
  exit 1
fi

echo "Checking Imagia root endpoint: ${ROOT_URL}"
root_code="$(curl -s -o /tmp/imagia-root-check.out -w '%{http_code}' --max-time 10 "${ROOT_URL}")"
if [[ "${root_code}" != "200" ]]; then
  echo "Unexpected root HTTP status: ${root_code}" >&2
  head -40 /tmp/imagia-root-check.out >&2 || true
  exit 1
fi

if command -v podman >/dev/null 2>&1 && podman ps --format '{{.Names}}' 2>/dev/null | grep -qx 'imagia'; then
  echo "Unexpected running Podman container: imagia" >&2
  exit 1
fi

if ! pgrep -af 'tsx server/prod.ts' >/dev/null; then
  echo "Imagia native Node process not found" >&2
  exit 1
fi

echo "OK: Imagia native runtime returned health=${health_code} root=${root_code}"
