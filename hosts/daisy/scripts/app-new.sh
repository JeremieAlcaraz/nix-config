#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: app-new.sh <app> <port> [host] [ctid] [dry-run|apply]

Compatibility alias for the first-class LXC host scaffold. The historical
hosts/daisy/apps/<app> creation path is retired and is never written.
EOF
}

APP="${1:-}"
PORT="${2:-}"
HOST="${3:-}"
CTID="${4:-}"
MODE="${5:-dry-run}"
[[ -n "$APP" && -n "$PORT" ]] || { usage >&2; exit 2; }
[[ "$APP" =~ ^[a-z][a-z0-9-]*$ ]] || { echo "Invalid app name: $APP" >&2; exit 2; }
[[ "$PORT" =~ ^[0-9]+$ ]] || { echo "Invalid port: $PORT" >&2; exit 2; }
case "$MODE" in dry-run|apply) ;; *) usage >&2; exit 2 ;; esac

if [[ -z "$HOST" || -z "$CTID" ]]; then
  cat <<EOF
DRY RUN: legacy nested Daisy app creation is retired.
No directory was created.

Choose a flower host and CTID, then use:
  just daisy-app-new $APP $PORT <host> <ctid>
  just daisy-app-new $APP $PORT <host> <ctid> apply
EOF
  exit 0
fi
[[ "$HOST" =~ ^[a-z][a-z0-9-]*$ ]] || { echo "Invalid host name: $HOST" >&2; exit 2; }
[[ "$CTID" =~ ^[0-9]+$ ]] || { echo "Invalid CTID: $CTID" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
exec "$ROOT/ops/proxmox/lxc-app-host/scaffold.sh" \
  --host "$HOST" --workload "$APP" --ctid "$CTID" --hypervisor daisy \
  --port "$PORT" --mode "$MODE"
