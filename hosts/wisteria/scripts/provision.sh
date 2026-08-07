#!/usr/bin/env bash
# Provision wisteria LXC on daisy.
# Wrapper around pve-ct-provider via `just host-provision wisteria`.
# Real provisioning logic lives in ops/proxmox/lxc-app-host/ and is invoked
# from the justfile. This file is the inventory entrypoint.
set -euo pipefail
MODE="${1:-dry-run}"
case "$MODE" in dry-run|apply) ;; *) echo "Usage: provision.sh [dry-run|apply]" >&2; exit 2 ;; esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
exec "$ROOT/just" host-provision wisteria --mode "$MODE"