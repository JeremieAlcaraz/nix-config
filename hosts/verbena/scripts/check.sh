#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
"$ROOT/ops/proxmox/nixos-template-pair/check.py" --root "$ROOT" --host verbena
exec "$ROOT/ops/proxmox/nixos-template-pair/check-guest-identity.sh" --host verbena
