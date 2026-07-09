#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: service-add.sh <service> <ct-host> <port> [dry-run|apply] [mode]

Dry-run by default. Apply calls the repo Tailscale service golden path:
  just ts-service-add <service> <ct-host> <port> tag:newmachine <mode>
EOF
}

SERVICE="${1:-}"
CT_HOST="${2:-}"
PORT="${3:-}"
MODE_ARG="${4:-dry-run}"
SERVE_MODE="${5:-http}"

if [[ -z "${SERVICE}" || -z "${CT_HOST}" || -z "${PORT}" ]]; then
  usage >&2
  exit 2
fi

if [[ ! "${PORT}" =~ ^[0-9]+$ ]]; then
  echo "Invalid port: ${PORT}" >&2
  exit 2
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"

cat <<EOF
Daisy service publication request:
- service: svc:${SERVICE}
- host: ${CT_HOST}
- port: ${PORT}
- mode: ${SERVE_MODE}
EOF

if [[ "${MODE_ARG}" != "apply" ]]; then
  cat <<EOF

DRY RUN: no changes made.
Apply only after the replacement app is live and smoke-tested:
  just daisy-service-add ${SERVICE} ${CT_HOST} ${PORT} apply ${SERVE_MODE}
EOF
  exit 0
fi

cd "${ROOT}"
just ts-service-add "${SERVICE}" "${CT_HOST}" "${PORT}" tag:newmachine "${SERVE_MODE}"
