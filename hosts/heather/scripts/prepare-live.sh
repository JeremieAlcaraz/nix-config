#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
case "$MODE" in dry-run|apply) ;; *) echo "Usage: prepare-live.sh [dry-run|apply]" >&2; exit 2 ;; esac
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SERVICE_DIR="$ROOT/hosts/heather/services/mimihome"
REMOTE_HOST="${HEATHER_TAILSCALE_TARGET:-root@heather}"

[[ -f "$SERVICE_DIR/prepare-mirror.sh" ]] || { echo "missing Mimihome mirror prerequisite declaration" >&2; exit 1; }

cat <<EOF
Heather Mimihome live prerequisite plan
  mode:   $MODE
  host:   heather (CT 158)
  action: create the non-login mimihome user and empty mirror/cache/state paths

Mutagen, application runtime, data restore, Tailscale Serve, Notion and backup remain unchanged.
EOF

if [[ "$MODE" == dry-run ]]; then
  echo "DRY RUN: no Tailscale SSH connection or remote change was made."
  exit 0
fi

command -v tailscale >/dev/null 2>&1 || { echo "tailscale CLI is required" >&2; exit 127; }
tar -C "$SERVICE_DIR" -czf - prepare-mirror.sh | \
  tailscale ssh "$REMOTE_HOST" \
  'set -euo pipefail; install -d -m 0755 -o root -g root /opt/infra/mimihome; tar --no-same-owner -xzf - -C /opt/infra/mimihome; chmod 0755 /opt/infra/mimihome/prepare-mirror.sh; /opt/infra/mimihome/prepare-mirror.sh'
