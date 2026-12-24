#!/usr/bin/env bash
set -euo pipefail

BASE="http://127.0.0.1:${SIGNAKIT_PORT:-3012}"

expect() {
  local want="$1" path="$2" code
  shift 2
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "$@" "${BASE}${path}")"
  [[ "${code}" == "${want}" ]] || { echo "Unexpected HTTP status for ${path}: ${code} (expected ${want})" >&2; exit 1; }
}

expect 200 /health
expect 200 /
expect 200 /signakit-extension.zip
expect 200 /__signakit-data -H 'Sec-Fetch-Site: same-origin'
expect 403 /__signakit-data

echo "OK: Signakit serves the studio, the extension archive and its data API"
