#!/usr/bin/env bash
set -euo pipefail

PORT="${OSS_PORT:-3010}"
HEALTH_URL="http://127.0.0.1:${PORT}/api/health"
ROOT_URL="http://127.0.0.1:${PORT}/"

echo "Checking OSS Observatory health endpoint: ${HEALTH_URL}"
health_code="$(curl -s -o /tmp/oss-health-check.out -w '%{http_code}' --max-time 10 "${HEALTH_URL}")"
if [[ "${health_code}" != "200" ]]; then
  echo "Unexpected health HTTP status: ${health_code}" >&2
  head -40 /tmp/oss-health-check.out >&2 || true
  exit 1
fi

echo "Checking OSS Observatory root endpoint: ${ROOT_URL}"
root_code="$(curl -s -o /tmp/oss-root-check.out -w '%{http_code}' --max-time 10 "${ROOT_URL}")"
case "${root_code}" in
  200|301|302|307|308) ;;
  *)
    echo "Unexpected root HTTP status: ${root_code}" >&2
    head -40 /tmp/oss-root-check.out >&2 || true
    exit 1
    ;;
esac

systemctl is-active --quiet oss.service
if systemctl is-active --quiet oss-proxy.service 2>/dev/null; then
  echo "oss-proxy.service should be retired, but is still active" >&2
  exit 1
fi
if systemctl is-enabled --quiet oss-proxy.service 2>/dev/null; then
  echo "oss-proxy.service should be retired, but is still enabled" >&2
  exit 1
fi
if [[ -e /etc/systemd/system/oss-proxy.service || -e /opt/daisy-apps/oss/oss-proxy.service ]]; then
  echo "oss-proxy.service should be retired, but unit files still exist" >&2
  exit 1
fi
if [[ -x /opt/daisy-apps/oss/app/.bin/pocketbase ]]; then
  /opt/daisy-apps/oss/app/.bin/pocketbase --version | grep -q '0.38.1'
fi

if systemctl is-enabled --quiet oss-ops.service 2>/dev/null; then
  echo "Checking OSS Observatory ops bridge: http://127.0.0.1:8788/health"
  ops_code="$(curl -s -o /tmp/oss-ops-health-check.out -w '%{http_code}' --max-time 10 http://127.0.0.1:8788/health)"
  if [[ "${ops_code}" != "200" ]]; then
    echo "Unexpected ops bridge HTTP status: ${ops_code}" >&2
    head -40 /tmp/oss-ops-health-check.out >&2 || true
    exit 1
  fi
  systemctl is-active --quiet oss-ops.service
else
  ops_code="disabled"
fi

echo "OK: OSS Observatory returned health=${health_code} root=${root_code} ops=${ops_code}"
