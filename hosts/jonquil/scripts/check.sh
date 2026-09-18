#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"

# Read-only: validates the declared machine and the separately deployed runtime.
"$ROOT/ops/proxmox/lxc-app-host/provision-host.sh" --host jonquil check
command -v tailscale >/dev/null 2>&1 || { echo "tailscale CLI is required" >&2; exit 127; }
tailscale ssh root@jonquil 'set -e; test -x /opt/infra/mimijob/check-runtime.sh; test -x /opt/infra/mimijob/check-initial-data.sh; /opt/infra/mimijob/check-runtime.sh; /opt/infra/mimijob/check-initial-data.sh'

printf '%s\n' 'Jonquil machine, Mimijob runtime and initial-data checks passed; backup and publication checks remain deferred.'
