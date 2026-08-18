#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: app-apply.sh <app> [ct-host] [dry-run|apply]

Default mode is dry-run. This helper only syncs repo app declaration files to an already-created CT.
It preserves remote secrets, backup env files, and common persistent data directories.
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
APP_DIR="$("${ROOT}/hosts/daisy/scripts/resolve-app-dir.sh" "${APP}" "${CT_HOST}")"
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

rsync -az --delete --no-owner --no-group \
  --exclude '.env' \
  --exclude '.env.local' \
  --exclude '.env.production' \
  --exclude '.env.development' \
  --exclude 'appdata/' \
  --exclude 'data/' \
  --exclude 'pb_data/' \
  --exclude 'storage/' \
  --exclude 'uploads/' \
  --exclude 'knowledge/' \
  --exclude 'serve-root' \
  --exclude 'serve-root/' \
  --exclude 'serve-root-previous' \
  --exclude 'serve-root-releases/' \
  --exclude 'kiwi-state/' \
  --exclude 'surreal/' \
  --exclude 'backup-source/' \
  --exclude 'bin/' \
  --exclude 'restic-backup.env' \
  --exclude 'restic-excludes.txt' \
  "${APP_DIR}/" "root@${CT_HOST}:${REMOTE_DIR}/"

ssh -o BatchMode=yes -o ConnectTimeout=10 "root@${CT_HOST}" "
  chmod +x '${REMOTE_DIR}/check.sh' || true
  find '${REMOTE_DIR}' -maxdepth 1 \
    ! -name '.env' \
    ! -name '.env.local' \
    ! -name '.env.production' \
    ! -name '.env.development' \
    ! -name 'appdata' \
    ! -name 'data' \
    ! -name 'pb_data' \
    ! -name 'storage' \
    ! -name 'uploads' \
    ! -name 'knowledge' \
    ! -name 'serve-root' \
    ! -name 'serve-root-previous' \
    ! -name 'serve-root-releases' \
    ! -name 'kiwi-state' \
    ! -name 'surreal' \
    ! -name 'backup-source' \
    ! -name 'bin' \
    ! -name 'restic-backup.env' \
    ! -name 'restic-excludes.txt' \
    -exec chown root:root {} +
  ls -la '${REMOTE_DIR}'
"
