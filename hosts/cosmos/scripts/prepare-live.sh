#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
case "$MODE" in dry-run|apply) ;; *) echo "Usage: prepare-live.sh [dry-run|apply]" >&2; exit 2 ;; esac
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SERVICE_DIR="$ROOT/hosts/cosmos/services/oss"
REMOTE_HOST="${COSMOS_SSH_HOST:-root@host.tailnet.example}"

cat <<EOF
Cosmos OSS live prerequisite plan
  mode:   $MODE
  host:   cosmos (CT 127)
  action: install pinned Node/Process Compose and create empty mirror/cache/runtime paths

The current oss services, PocketBase data, Tailscale, Notion and Mutagen session remain unchanged.
EOF

if [[ "$MODE" == dry-run ]]; then
  echo "DRY RUN: no remote change was made."
  exit 0
fi

tar -C "$SERVICE_DIR" -czf - bootstrap-live.sh runtime-versions.env | \
  ssh -o BatchMode=yes -o ConnectTimeout=10 "$REMOTE_HOST" \
  "install -d -m 0755 -o root -g root /opt/daisy-apps/oss && tar --no-same-owner -xzf - -C /opt/daisy-apps/oss && chmod 0755 /opt/daisy-apps/oss/bootstrap-live.sh"
ssh -o BatchMode=yes -o ConnectTimeout=10 "$REMOTE_HOST" "/opt/daisy-apps/oss/bootstrap-live.sh"
