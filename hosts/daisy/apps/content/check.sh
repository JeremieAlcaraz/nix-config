#!/usr/bin/env bash
set -euo pipefail

PORT="${CONTENT_PORT:-3011}"
TREE_URL="http://127.0.0.1:${PORT}/api/kiwi/tree"
ROOT_URL="http://127.0.0.1:${PORT}/"

echo "Checking Content KiwiFS tree endpoint: ${TREE_URL}"
tree_code="$(curl -s -o /tmp/content-tree-check.out -w '%{http_code}' --max-time 12 "${TREE_URL}")"
if [[ "${tree_code}" != "200" ]]; then
  echo "Unexpected tree HTTP status: ${tree_code}" >&2
  head -40 /tmp/content-tree-check.out >&2 || true
  exit 1
fi
jq -e '.isDir == true and (.children | length > 0)' /tmp/content-tree-check.out >/dev/null

echo "Checking Content root endpoint: ${ROOT_URL}"
root_code="$(curl -s -o /tmp/content-root-check.out -w '%{http_code}' --max-time 12 "${ROOT_URL}")"
case "${root_code}" in
  200|301|302|307|308) ;;
  *)
    echo "Unexpected root HTTP status: ${root_code}" >&2
    head -40 /tmp/content-root-check.out >&2 || true
    exit 1
    ;;
esac

systemctl is-active --quiet content.service
test -x /opt/daisy-apps/content/bin/kiwifs
/opt/daisy-apps/content/bin/kiwifs --version | grep -q 'v0.20.1-content-runtime.10'
systemctl is-active --quiet content-publish.timer

echo "OK: Content returned tree=${tree_code} root=${root_code}"
