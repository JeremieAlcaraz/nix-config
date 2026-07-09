#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: app-apply.sh <app> [ct-host] [dry-run|apply]

Default mode is dry-run. This helper only syncs repo app files to an already-created CT.
It does not create CTs, install packages, start services, or change Tailscale.
EOF
}

APP="${1:-}"
CT_HOST="${2:-}"
MODE="${3:-dry-run}"

if [[ -z "${APP}" ]]; then
  usage >&2
  exit 2
fi

if [[ ! "${APP}" =~ ^[a-z][a-z0-9-]*$ ]]; then
  echo "Invalid app name: ${APP}. Use lowercase letters, numbers and dashes; start with a letter." >&2
  exit 2
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
APP_DIR="${ROOT}/hosts/daisy/apps/${APP}"
REMOTE_DIR="/opt/daisy-apps/${APP}"

[[ -d "${APP_DIR}" ]] || { echo "Missing app directory: ${APP_DIR}" >&2; exit 1; }

if [[ -z "${CT_HOST}" || "${MODE}" != "apply" ]]; then
  cat <<EOF
DRY RUN: would sync ${APP_DIR}/ to root@${CT_HOST:-<ct-host>}:${REMOTE_DIR}/

Apply explicitly with:
  just daisy-app-apply ${APP} <ct-host> apply

Preconditions:
- CT exists and is reachable over SSH.
- Secrets are handled via SOPS or remote-only env files, not committed templates.
- App-specific backup/restore path is documented.
EOF
  exit 0
fi

ssh -o BatchMode=yes -o ConnectTimeout=10 "root@${CT_HOST}" "mkdir -p '${REMOTE_DIR}'"

rsync -az --delete \
  --exclude '.env' \
  "${APP_DIR}/" "root@${CT_HOST}:${REMOTE_DIR}/"

ssh -o BatchMode=yes -o ConnectTimeout=10 "root@${CT_HOST}" "chmod +x '${REMOTE_DIR}/check.sh' || true; ls -la '${REMOTE_DIR}'"
