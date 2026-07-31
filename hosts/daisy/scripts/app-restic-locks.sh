#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF' >&2
Usage: app-restic-locks.sh <app> <ct-host> [repo] [diagnose|unlock] [lock-ids-csv] [confirmation]

Examples:
  app-restic-locks.sh garage lotus
  app-restic-locks.sh garage lotus rclone:gdrive_capsule:garage unlock LOCK_IDS_CSV CONFIRMATION_FROM_DIAGNOSIS
EOF
}

APP="${1:-}"
CT_HOST="${2:-}"
REPO="${3:-rclone:gdrive_capsule:${APP}}"
MODE="${4:-diagnose}"
LOCK_ID="${5:-}"
CONFIRMATION="${6:-}"

[[ -n "$APP" && -n "$CT_HOST" ]] || { usage; exit 2; }
[[ "$APP" =~ ^[a-z][a-z0-9-]*$ ]] || { echo "Invalid app name: $APP" >&2; exit 2; }
[[ "$CT_HOST" =~ ^[a-z][a-z0-9-]*$ ]] || { echo "Invalid CT host: $CT_HOST" >&2; exit 2; }
case "$MODE" in diagnose|unlock) ;; *) usage; exit 2 ;; esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
"$ROOT/hosts/daisy/scripts/resolve-app-dir.sh" "$APP" "$CT_HOST" >/dev/null

DIAGNOSTIC="$ROOT/hosts/daisy/scripts/app-restic-lock-diagnostics.sh"
printf -v remote_args ' %q' "$APP" "$REPO" "$MODE" "$LOCK_ID" "$CONFIRMATION"
ssh -o BatchMode=yes -o ConnectTimeout=10 "root@${CT_HOST}" \
  "if test -x /opt/daisy-apps/_shared/restic-lock-diagnostics.sh; then /opt/daisy-apps/_shared/restic-lock-diagnostics.sh${remote_args}; else bash -s --${remote_args}; fi" \
  <"$DIAGNOSTIC"
