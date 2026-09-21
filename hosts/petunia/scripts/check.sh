#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
"$ROOT/ops/proxmox/lxc-app-host/provision-host.sh" --host petunia check
command -v tailscale >/dev/null 2>&1 || { echo 'tailscale CLI is required' >&2; exit 127; }
tailscale ssh root@petunia 'set -e; test -x /opt/mimimacro/ops/check-runtime.sh; /opt/mimimacro/ops/check-runtime.sh; systemctl --failed --no-pager --no-legend | grep -q . && exit 1 || true'
"$ROOT/hosts/petunia/services/mimimacro/backup/check.sh"
printf '%s\n' 'Petunia machine, MimiMacro runtime and encrypted backup checks passed.'
