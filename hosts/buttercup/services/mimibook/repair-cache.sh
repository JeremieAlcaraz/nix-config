#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-dry-run}"
case "$MODE" in dry-run|apply) ;; *) echo "Usage: repair-cache.sh [dry-run|apply]" >&2; exit 2 ;; esac
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REMOTE_HOST="${BUTTERCUP_TAILSCALE_TARGET:-root@buttercup}"
printf 'Mimibook cache repair: %s on %s\n' "$MODE" "$REMOTE_HOST"
printf 'Converge corepack/pnpm-store ownership, install corrected declarations, restart mimibook.service.\n'
if [[ "$MODE" == dry-run ]]; then exit 0; fi
COPYFILE_DISABLE=1 tar -C "$ROOT" -czf - converge-cache.sh install-runtime.sh check.sh check-package-managers.py mimibook.service smoke.sh | \
  tailscale ssh "$REMOTE_HOST" 'set -eu
    systemctl stop mimibook.service
    tar --no-same-owner -xzf - -C /opt/infra/mimibook
    chown root:root /opt/infra/mimibook/converge-cache.sh /opt/infra/mimibook/install-runtime.sh /opt/infra/mimibook/check.sh
    chmod 0755 /opt/infra/mimibook/converge-cache.sh /opt/infra/mimibook/install-runtime.sh /opt/infra/mimibook/check.sh /opt/infra/mimibook/smoke.sh
    chmod 0644 /opt/infra/mimibook/check-package-managers.py
    bash /opt/infra/mimibook/converge-cache.sh
    install -m 0644 -o root -g root /opt/infra/mimibook/mimibook.service /etc/systemd/system/mimibook.service
    systemctl daemon-reload
    systemctl start mimibook.service'
# Verification is separate so a transport failure never triggers an automatic replay.
printf 'Cache repair applied; run just host-check buttercup and verify the canonical HTTPS URL.\n'
