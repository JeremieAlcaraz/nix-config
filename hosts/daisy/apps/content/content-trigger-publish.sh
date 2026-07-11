#!/usr/bin/env bash
set -euo pipefail

if [[ -f /opt/daisy-apps/content/publish.env ]]; then
  set -a
  # shellcheck disable=SC1091
  source /opt/daisy-apps/content/publish.env
  set +a
fi

SERVICE_NAME="${CONTENT_PUBLISH_SERVICE_NAME:-content-publish.service}"
STATUS_SCRIPT="${CONTENT_PUBLISH_STATUS_SCRIPT:-/opt/daisy-apps/content/scripts/content-publish-status.sh}"

if ! command -v systemctl >/dev/null 2>&1; then
  echo "content trigger requires systemctl" >&2
  exit 1
fi

start_rc=0
systemctl start "${SERVICE_NAME}" || start_rc=$?

if [[ "${start_rc}" -ne 0 ]]; then
  systemctl status "${SERVICE_NAME}" --no-pager --lines=80 >&2 || true
  if [[ -x "${STATUS_SCRIPT}" ]]; then
    "${STATUS_SCRIPT}" || true
  fi
  exit "${start_rc}"
fi

if [[ ! -x "${STATUS_SCRIPT}" ]]; then
  echo "missing executable status script: ${STATUS_SCRIPT}" >&2
  exit 1
fi

"${STATUS_SCRIPT}"
