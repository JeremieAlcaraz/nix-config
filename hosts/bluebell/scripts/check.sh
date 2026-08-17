#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
RUNTIME_CHECK="$ROOT/hosts/bluebell/services/content-dev/check.sh"

"$ROOT/ops/proxmox/lxc-app-host/provision-host.sh" --host bluebell check

tailscale ssh root@bluebell 'bash -s' < "$RUNTIME_CHECK"
