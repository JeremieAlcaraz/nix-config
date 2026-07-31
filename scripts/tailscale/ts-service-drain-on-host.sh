#!/usr/bin/env bash
set -euo pipefail

if [[ "$#" -lt 2 || "$#" -gt 3 ]]; then
  echo "Usage: $0 <host> <service> [dry-run|apply]" >&2
  exit 1
fi

HOST="$1"
SERVICE="${2#svc:}"
MODE="${3:-dry-run}"
SVC="svc:$SERVICE"

case "$MODE" in
  dry-run)
    cat <<EOF
Tailscale service drain plan
  host:       $HOST
  service:    $SVC
  endpoint:   HTTPS 443
  action:     drain then remove only this endpoint
  preserves:  other Serve services, Tailscale identity, backend process and data
  restore:    just ts-service-add $SERVICE $HOST <backend-port>
EOF
    ;;
  apply)
    ssh "$HOST" bash -s -- "$SVC" <<'REMOTE'
set -euo pipefail
SVC="$1"
tailscale serve drain "$SVC"
tailscale serve --service="$SVC" --https=443 off
config="$(tailscale serve get-config --all)"
SERVE_CONFIG="$config" SVC="$SVC" python3 - <<'PY'
import json
import os

config = json.loads(os.environ["SERVE_CONFIG"])
services = config.get("services", config.get("Services", {}))
assert os.environ["SVC"] not in services, config
PY
REMOTE
    echo "Drained and removed HTTPS 443 for $SVC on $HOST"
    ;;
  *)
    echo "ERROR: mode must be dry-run or apply" >&2
    exit 2
    ;;
esac
