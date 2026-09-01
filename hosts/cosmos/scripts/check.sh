#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
if tailscale ssh root@cosmos 'systemctl is-active --quiet oss-live.service'; then
  exec "$ROOT/hosts/cosmos/scripts/runtime.sh" check
fi
exec "$ROOT/hosts/daisy/scripts/app-check.sh" "oss" "cosmos"
