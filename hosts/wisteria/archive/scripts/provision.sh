#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
exec "$ROOT/ops/proxmox/lxc-app-host/provision-host.sh" --host "wisteria" "${1:-dry-run}"
