#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
case "$MODE" in dry-run|apply) ;; *) echo "Usage: prepare-live.sh [dry-run|apply]" >&2; exit 2 ;; esac
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SERVICE_DIR="$ROOT/hosts/buttercup/services/mimibook"
REMOTE_HOST="${BUTTERCUP_TAILSCALE_TARGET:-root@buttercup}"

[[ -f "$SERVICE_DIR/prepare-mirror.sh" ]] || { echo "missing Mimibook mirror prerequisite declaration" >&2; exit 1; }

cat <<EOF
Buttercup Mimibook live prerequisite plan
  mode:   $MODE
  host:   buttercup (CT 156)
  action: create the non-login mimibook user and empty mirror/cache/state paths

Application runtime, Mutagen, Tailscale Serve, Notion and backup remain unchanged.
EOF

if [[ "$MODE" == dry-run ]]; then
  echo "DRY RUN: no Tailscale SSH connection or remote change was made."
  exit 0
fi

command -v tailscale >/dev/null 2>&1 || { echo "tailscale CLI is required" >&2; exit 127; }
tar -C "$SERVICE_DIR" -czf - prepare-mirror.sh | \
  tailscale ssh "$REMOTE_HOST" \
  'set -euo pipefail; install -d -m 0755 -o root -g root /opt/infra/mimibook; tar --no-same-owner -xzf - -C /opt/infra/mimibook; chmod 0755 /opt/infra/mimibook/prepare-mirror.sh; /opt/infra/mimibook/prepare-mirror.sh'
