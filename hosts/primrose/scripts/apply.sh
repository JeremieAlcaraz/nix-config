#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-dry-run}"
case "$MODE" in dry-run|apply) ;; *) echo "Usage: apply.sh [dry-run|apply]" >&2; exit 2 ;; esac
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
"$ROOT/hosts/daisy/scripts/cal-worker-render-secrets.sh" primrose false disabled "$MODE"
exec "$ROOT/hosts/daisy/scripts/cal-worker-deploy.sh" primrose "$MODE"
