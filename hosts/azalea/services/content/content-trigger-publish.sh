#!/usr/bin/env bash
set -euo pipefail

if [[ -f /opt/daisy-apps/content/publish.env ]]; then
  set -a
  # shellcheck disable=SC1091
  source /opt/daisy-apps/content/publish.env
  set +a
fi
# Production content has one canonical Git source; do not inherit a retired repo alias.
CONTENT_REPO_URL="https://host.tailnet.example/jeremiealcaraz/j12zcontent.git"
CONTENT_APP_DIR="/opt/daisy-apps/content"
CONTENT_CHECKOUT_DIR="${CONTENT_APP_DIR}/knowledge"
CONTENT_CONTENT_ROOT="${CONTENT_CHECKOUT_DIR}/content"
CONTENT_SERVE_ROOT_DIR="${CONTENT_APP_DIR}/serve-root"
CONTENT_RELEASES_DIR="${CONTENT_APP_DIR}/serve-root-releases"
CONTENT_SURREAL_DIR="${CONTENT_APP_DIR}/surreal"
export CONTENT_REPO_URL CONTENT_APP_DIR CONTENT_CHECKOUT_DIR CONTENT_CONTENT_ROOT
export CONTENT_SERVE_ROOT_DIR CONTENT_RELEASES_DIR CONTENT_SURREAL_DIR

SERVICE_NAME="${CONTENT_PUBLISH_SERVICE_NAME:-content-publish.service}"
PUBLISH_SCRIPT="${CONTENT_PUBLISH_SCRIPT:-/opt/daisy-apps/content/content-pull-publish.sh}"
STATUS_SCRIPT="${CONTENT_PUBLISH_STATUS_SCRIPT:-/opt/daisy-apps/content/content-publish-status.sh}"
REQUESTED_COMMIT=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --commit)
      [[ $# -ge 2 ]] || { echo "--commit requires a full Git SHA" >&2; exit 2; }
      REQUESTED_COMMIT="$2"
      shift 2
      ;;
    *)
      echo "unknown argument: $1" >&2
      exit 2
      ;;
  esac
done
if [[ -n "$REQUESTED_COMMIT" && ! "$REQUESTED_COMMIT" =~ ^[0-9a-f]{40}$ ]]; then
  echo "--commit requires a full lowercase Git SHA" >&2
  exit 2
fi

if ! command -v systemctl >/dev/null 2>&1; then
  echo "content trigger requires systemctl" >&2
  exit 1
fi

start_rc=0
if [[ -n "$REQUESTED_COMMIT" ]]; then
  [[ -x "$PUBLISH_SCRIPT" ]] || { echo "missing executable publish script: $PUBLISH_SCRIPT" >&2; exit 1; }
  "$PUBLISH_SCRIPT" --commit "$REQUESTED_COMMIT" || start_rc=$?
else
  systemctl start "${SERVICE_NAME}" || start_rc=$?
fi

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
