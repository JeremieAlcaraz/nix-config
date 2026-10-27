#!/usr/bin/env bash
# Run the cache-only Linux/root fixture on Buttercup; production caches are untouched.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
REMOTE_HOST="${BUTTERCUP_TAILSCALE_TARGET:-root@buttercup}"
COPYFILE_DISABLE=1 tar -C "$ROOT" -czf - hosts/buttercup/services/mimibook/converge-cache.sh tests/inventory/test-mimibook-cache.sh | \
  tailscale ssh "$REMOTE_HOST" 'set -eu
    install -d -m 0755 /var/tmp/mimibook-cache-regression
    tar --no-same-owner -xzf - -C /var/tmp/mimibook-cache-regression
    bash /var/tmp/mimibook-cache-regression/tests/inventory/test-mimibook-cache.sh
    rm -r /var/tmp/mimibook-cache-regression'
