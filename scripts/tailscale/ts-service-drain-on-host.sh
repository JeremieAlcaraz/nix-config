#!/usr/bin/env bash
set -euo pipefail

if [[ "$#" -lt 2 || "$#" -gt 4 ]]; then
  echo "Usage: $0 <host> <service> [dry-run|apply] [ssh|tailscale-ssh]" >&2
  exit 1
fi

HOST="$1"
SERVICE="${2#svc:}"
MODE="${3:-dry-run}"
TRANSPORT_OVERRIDE="${4:-}"
SVC="svc:$SERVICE"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SERVICES_FILE="$ROOT/ops/tailscale/services.json"

IFS='|' read -r SERVICE_MODE TRANSPORT < <(python3 - "$SERVICES_FILE" "$SERVICE" <<'PY'
import json
import sys

path, name = sys.argv[1:]
with open(path, encoding="utf-8") as handle:
    payload = json.load(handle)
for service in payload.get("services", []):
    if service.get("name") == name:
        print(f'{service.get("mode", "http")}|{service.get("transport", "ssh")}')
        break
else:
    print("http|ssh")
PY
)
if [[ -n "$TRANSPORT_OVERRIDE" ]]; then
  TRANSPORT="$TRANSPORT_OVERRIDE"
fi

case "$TRANSPORT" in
  ssh) REMOTE_SHELL=(ssh) ;;
  tailscale-ssh) REMOTE_SHELL=(tailscale ssh) ;;
  *) echo "ERROR: unsupported declared transport for $SVC: $TRANSPORT" >&2; exit 2 ;;
esac

case "$SERVICE_MODE" in
  http|https-insecure) OFF_FLAG="--https=443" ;;
  tls-terminated-tcp) OFF_FLAG="--tls-terminated-tcp=443" ;;
  tcp) OFF_FLAG="--tcp=443" ;;
  *) echo "ERROR: unsupported declared mode for $SVC: $SERVICE_MODE" >&2; exit 2 ;;
esac

case "$MODE" in
  dry-run)
    cat <<EOF
Tailscale service drain plan
  host:       $HOST
  service:    $SVC
  endpoint:   HTTPS 443
  mode:       $SERVICE_MODE
  action:     drain then remove only this endpoint
  preserves:  other Serve services, Tailscale identity, backend process and data
  transport:  $TRANSPORT
  restore:    just ts-service-add $SERVICE $HOST <backend-port> tag:newmachine $SERVICE_MODE $TRANSPORT
EOF
    ;;
  apply)
    "${REMOTE_SHELL[@]}" "$HOST" bash -s -- "$SVC" "$OFF_FLAG" <<'REMOTE'
set -euo pipefail
SVC="$1"
OFF_FLAG="$2"
tailscale serve drain "$SVC"
tailscale serve --service="$SVC" "$OFF_FLAG" off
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
