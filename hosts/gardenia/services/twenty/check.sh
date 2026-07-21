#!/usr/bin/env bash
set -euo pipefail

PORT="${TWENTY_PORT:-3000}"
HEALTH_URL="http://127.0.0.1:${PORT}/healthz"
ROOT_URL="http://127.0.0.1:${PORT}/"

echo "Checking Twenty health endpoint: ${HEALTH_URL}"
health_code="$(curl -s -o /tmp/twenty-health-check.out -w '%{http_code}' --max-time 15 "${HEALTH_URL}")"
if [[ "${health_code}" != "200" ]]; then
  echo "Unexpected health HTTP status: ${health_code}" >&2
  head -40 /tmp/twenty-health-check.out >&2 || true
  exit 1
fi

echo "Checking Twenty root endpoint: ${ROOT_URL}"
root_code="$(curl -s -o /tmp/twenty-root-check.out -w '%{http_code}' --max-time 15 "${ROOT_URL}")"
case "${root_code}" in
  200|301|302|307|308) ;;
  *)
    echo "Unexpected root HTTP status: ${root_code}" >&2
    head -40 /tmp/twenty-root-check.out >&2 || true
    exit 1
    ;;
esac

echo "Checking Twenty containers"
for name in twenty-db twenty-redis twenty-server twenty-worker; do
  podman inspect -f '{{.State.Status}}' "${name}" | grep -q '^running$'
done

echo "OK: Twenty returned health=${health_code} root=${root_code}"
