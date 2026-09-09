#!/usr/bin/env bash
set -euo pipefail
REMOTE_HOST="${BUTTERCUP_TAILSCALE_TARGET:-root@buttercup}"
command -v tailscale >/dev/null 2>&1 || { echo "tailscale CLI is required" >&2; exit 127; }
tailscale ssh "$REMOTE_HOST" '/opt/infra/mimibook/workspaces/check-controller.sh'
