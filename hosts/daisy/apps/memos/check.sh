#!/usr/bin/env bash
set -euo pipefail

PORT="${MEMOS_PORT:-5230}"
URL="http://127.0.0.1:${PORT}/"

echo "Checking Memos local endpoint: ${URL}"
code="$(curl -s -o /tmp/memos-check.out -w '%{http_code}' --max-time 10 "${URL}")"
if [[ "${code}" != "200" ]]; then
  echo "Unexpected HTTP status: ${code}" >&2
  head -40 /tmp/memos-check.out >&2 || true
  exit 1
fi

echo "OK: Memos returned HTTP ${code}"
