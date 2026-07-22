#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
"$ROOT/scripts/inventory/check-host-runtime.sh" --host snowdrop
exec "$ROOT/ops/proxmox/qemu-host/reconcile-identity.py" --host snowdrop check
