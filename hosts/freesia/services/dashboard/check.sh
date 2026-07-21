#!/usr/bin/env bash
set -euo pipefail

PORT="${DASHBOARD_PORT:-7575}"
APP_DIR="${DASHBOARD_APP_DIR:-/opt/daisy-apps/dashboard}"
RELEASE_CONF="${APP_DIR}/release.conf"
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

echo "Checking Dashboard login page rendering"
login_code="$(curl -s -L -o /tmp/dashboard-login-check.out -w '%{http_code}' --max-time 10 "${ROOT_URL}")"
if [[ "${login_code}" != "200" ]]; then
  echo "Unexpected login HTTP status after redirects: ${login_code}" >&2
  head -40 /tmp/dashboard-login-check.out >&2 || true
  exit 1
fi
if ! grep -qi 'Login\|Log in to your account' /tmp/dashboard-login-check.out; then
  echo "Dashboard root did not render the expected login page text" >&2
  head -40 /tmp/dashboard-login-check.out >&2 || true
  exit 1
fi

if [[ -f "${RELEASE_CONF}" ]] && command -v podman >/dev/null 2>&1; then
  # shellcheck disable=SC1090
  source "${RELEASE_CONF}"
  expected_digest="${DASHBOARD_IMAGE##*@}"
  live_image="$(podman ps --filter name=dashboard --format '{{.Image}}' | head -1)"
  echo "Checking Dashboard container image digest: ${expected_digest}"
  if [[ -z "${live_image}" || "${live_image}" != *"${expected_digest}" ]]; then
    echo "Dashboard container image does not match release.conf: live='${live_image}' expected='${DASHBOARD_IMAGE}'" >&2
    exit 1
  fi
  if podman inspect dashboard --format '{{range .Config.Env}}{{println .}}{{end}}' | grep -q '^DASHBOARD_IMAGE='; then
    echo "DASHBOARD_IMAGE leaked into the container environment; keep image selection in release.conf only" >&2
    exit 1
  fi
fi

echo "OK: Dashboard returned health=${health_code} root=${root_code} login=${login_code}"
