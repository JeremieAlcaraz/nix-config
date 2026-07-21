#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: app-logs.sh <app> <ct-host> [unit]

Tail logs on an already-created app CT. Defaults to <app>.service.
EOF
}

APP="${1:-}"
CT_HOST="${2:-}"
UNIT="${3:-}"

if [[ -z "${APP}" || -z "${CT_HOST}" ]]; then
  usage >&2
  exit 2
fi

if [[ ! "${APP}" =~ ^[a-z][a-z0-9-]*$ ]]; then
  echo "Invalid app name: ${APP}. Use lowercase letters, numbers and dashes; start with a letter." >&2
  exit 2
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
"$ROOT/hosts/daisy/scripts/resolve-app-dir.sh" "$APP" "$CT_HOST" >/dev/null
UNIT="${UNIT:-${APP}.service}"
ssh -t "root@${CT_HOST}" "journalctl -u '${UNIT}' -n 100 -f"
