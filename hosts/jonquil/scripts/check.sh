#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"

# Read-only: validates the Proxmox configuration, power state, hostname and
# Tailscale machine identity declared by the Jonquil inventory.
"$ROOT/ops/proxmox/lxc-app-host/provision-host.sh" --host jonquil check

printf '%s\n' 'Jonquil machine boundary check OK; workload checks are intentionally deferred to infra #788.'
