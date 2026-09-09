#!/usr/bin/env bash
set -euo pipefail
REMOTE_HOST="${BUTTERCUP_TAILSCALE_TARGET:-root@buttercup}"
command -v tailscale >/dev/null 2>&1 || { echo "tailscale CLI is required" >&2; exit 127; }
if ! tailscale ssh "$REMOTE_HOST" '/opt/infra/mimibook/workspaces/check-controller.sh'; then
  tailscale ssh "$REMOTE_HOST" '
    systemctl status mimibook-workspace-controller.service --no-pager || true
    journalctl -u mimibook-workspace-controller.service -n 80 --no-pager || true
    stat -c "%U:%G:%a %n" /srv/mimibook/git /srv/mimibook/workspaces /var/lib/mimibook-workspaces 2>/dev/null || true
    find /srv/mimibook/git /var/lib/mimibook-workspaces -maxdepth 3 -printf "%u:%g:%m %p\n" 2>/dev/null | head -80 || true
    ps -eo pid,etimes,user,args | grep -E "install-controller|apt-get|dpkg|controller.py" | grep -v grep || true
  ' >&2
  exit 1
fi
