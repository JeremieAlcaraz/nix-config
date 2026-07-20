#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: app-check.sh <app> [ct-host]

Without ct-host: validate the local repo declaration.
With ct-host: also run /opt/daisy-apps/<app>/check.sh on the remote CT if present.
EOF
}

APP="${1:-}"
CT_HOST="${2:-}"

if [[ -z "${APP}" ]]; then
  usage >&2
  exit 2
fi

if [[ ! "${APP}" =~ ^[a-z][a-z0-9-]*$ ]]; then
  echo "Invalid app name: ${APP}. Use lowercase letters, numbers and dashes; start with a letter." >&2
  exit 2
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
APP_DIR="$("${ROOT}/hosts/daisy/scripts/resolve-app-dir.sh" "${APP}" "${CT_HOST}")"

[[ -d "${APP_DIR}" ]] || { echo "Missing app directory: ${APP_DIR}" >&2; exit 1; }
[[ -f "${APP_DIR}/README.md" ]] || { echo "Missing README.md" >&2; exit 1; }
[[ -f "${APP_DIR}/process-compose.yml" ]] || { echo "Missing process-compose.yml" >&2; exit 1; }
[[ -f "${APP_DIR}/.env.template" ]] || { echo "Missing .env.template" >&2; exit 1; }
[[ -x "${APP_DIR}/check.sh" ]] || { echo "Missing executable check.sh" >&2; exit 1; }

if grep -R -E '(PASSWORD|TOKEN|SECRET)=([^<{[:space:]]|$)|PRIVATE KEY|BEGIN .* KEY' "${APP_DIR}" >/dev/null; then
  echo "Potential secret-looking material found in ${APP_DIR}; inspect before committing." >&2
  exit 1
fi

printf 'Local declaration OK: %s\n' "${APP}"

if [[ -n "${CT_HOST}" ]]; then
  ssh -o BatchMode=yes -o ConnectTimeout=10 "root@${CT_HOST}" "test -x /opt/daisy-apps/${APP}/check.sh && /opt/daisy-apps/${APP}/check.sh"
fi
