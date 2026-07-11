#!/usr/bin/env bash
set -euo pipefail
PORT="${DOCUMENTS_PORT:-3013}"
HEALTH_URL="http://127.0.0.1:${PORT}/api/health"
ROOT_URL="http://127.0.0.1:${PORT}/"

echo "Checking Documents health endpoint: ${HEALTH_URL}"
health_code="$(curl -s -o /tmp/documents-health-check.out -w '%{http_code}' --max-time 12 "${HEALTH_URL}")"
if [[ "${health_code}" != "200" ]]; then
  echo "Unexpected health HTTP status: ${health_code}" >&2
  head -40 /tmp/documents-health-check.out >&2 || true
  exit 1
fi

echo "Checking Documents root endpoint: ${ROOT_URL}"
root_code="$(curl -s -o /tmp/documents-root-check.out -w '%{http_code}' --max-time 12 "${ROOT_URL}")"
case "${root_code}" in
  200|301|302|307|308) ;;
  *)
    echo "Unexpected root HTTP status: ${root_code}" >&2
    head -40 /tmp/documents-root-check.out >&2 || true
    exit 1
    ;;
esac

podman inspect -f '{{.State.Status}}' documents | grep -q '^running$'
systemctl is-active --quiet documents-proxy.service

echo "OK: Documents returned health=${health_code} root=${root_code}"
