#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
exec "$ROOT/ops/proxmox/nixos-template-pair/check.py" --root "$ROOT" --host edelweiss
