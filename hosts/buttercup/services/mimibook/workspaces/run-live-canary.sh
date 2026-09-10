#!/usr/bin/env bash
set -euo pipefail

CONFIRMATION="${1:-}"
REMOTE_HOST="${BUTTERCUP_TAILSCALE_TARGET:-root@buttercup}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[[ "$CONFIRMATION" == buttercup ]] || {
  echo "exact confirmation required: buttercup" >&2
  exit 2
}
command -v tailscale >/dev/null 2>&1 || { echo "tailscale CLI is required" >&2; exit 127; }

echo "Running disposable Mimibook Git boundary canary on Buttercup." >&2
if ! tailscale ssh "$REMOTE_HOST" 'python3 -' < "$ROOT/live-canary.py"; then
  tailscale ssh "$REMOTE_HOST" \
    'journalctl -u mimibook-workspace-controller.service -n 80 --no-pager | grep -F '"'"'"event":"git_failed"'"'"' | tail -5' >&2 || true
  exit 1
fi
