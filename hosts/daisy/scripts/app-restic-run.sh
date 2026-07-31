#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: app-restic-run.sh <app> <ct-host> [max-wait-seconds] [poll-seconds]

Starts a Daisy app Restic service without blocking in systemctl, or follows an
already active invocation. A timeout never stops the service or starts a second
backup. The final JSON state is written to stdout; progress is written to stderr.
EOF
}

APP="${1:-}"
CT_HOST="${2:-}"
MAX_WAIT_SECONDS="${3:-1800}"
POLL_SECONDS="${4:-5}"

if [[ -z "$APP" || -z "$CT_HOST" ]]; then usage >&2; exit 2; fi
[[ "$APP" =~ ^[a-z][a-z0-9-]*$ ]] || { echo "Invalid app name: $APP" >&2; exit 2; }
[[ "$CT_HOST" =~ ^[a-z][a-z0-9-]*$ ]] || { echo "Invalid CT host: $CT_HOST" >&2; exit 2; }
[[ "$MAX_WAIT_SECONDS" =~ ^[0-9]+$ ]] || { echo 'max wait must be a non-negative integer' >&2; exit 2; }
[[ "$POLL_SECONDS" =~ ^[0-9]+([.][0-9]+)?$ ]] || { echo 'poll interval must be numeric' >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
"$ROOT/hosts/daisy/scripts/resolve-app-dir.sh" "$APP" "$CT_HOST" >/dev/null

ssh -o BatchMode=yes -o ConnectTimeout=10 "root@${CT_HOST}" \
  "/opt/daisy-apps/_shared/restic-trigger.sh '$APP' '$MAX_WAIT_SECONDS' '$POLL_SECONDS'"
