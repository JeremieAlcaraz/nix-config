#!/usr/bin/env bash
set -euo pipefail
PORT="${DOCUMENTS_PORT:-3013}"
HEALTH_URL="http://127.0.0.1:${PORT}/api/health"
ROOT_URL="http://127.0.0.1:${PORT}/"

if ! systemctl is-active --quiet documents.service; then
  echo "documents.service is not active" >&2
  systemctl status documents.service --no-pager -l >&2 || true
  exit 1
fi

if ! systemctl is-active --quiet documents-proxy.service; then
  echo "documents-proxy.service is not active" >&2
  systemctl status documents-proxy.service --no-pager -l >&2 || true
  exit 1
fi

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

if command -v podman >/dev/null 2>&1 && podman ps --format '{{.Names}}' 2>/dev/null | grep -qx 'documents'; then
  echo "Unexpected running Podman container: documents" >&2
  exit 1
fi

if ! pgrep -af 'tsx server/prod.ts' >/dev/null; then
  echo "Documents native Node process not found" >&2
  exit 1
fi

echo "OK: Documents native runtime returned health=${health_code} root=${root_code}"
