#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-dry-run}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
case "$MODE" in
  dry-run)
    printf '%s\n' 'Buttercup Node-only repair: 22.14.0 -> 22.23.4 (official archive + SHA256).' \
      'Stage and check Node, SQLite/Pi imports and cached pnpm before stopping Mimibook.' \
      'Suspend the backup timer during the swap; retain old Node and pins; restart and check routes.' \
      'No APT, dependency install, model call, data migration or Git operation. No automatic replay.' \
      'DRY RUN: no SSH and no mutation.'
    ;;
  status)
    tailscale ssh root@buttercup 'python3 /opt/infra/mimibook/node-upgrade/upgrade-node.py status'
    ;;
  apply)
    COPYFILE_DISABLE=1 tar --no-xattrs -C "$ROOT" -czf - upgrade-node.py runtime-versions.conf | \
      tailscale ssh root@buttercup 'set -eu
        test ! -e /opt/infra/mimibook/node-upgrade/receipt.json
        install -d -m 0755 -o root -g root /opt/infra/mimibook/node-upgrade
        tar --no-same-owner -xzf - -C /opt/infra/mimibook/node-upgrade
        chown root:root /opt/infra/mimibook/node-upgrade/upgrade-node.py /opt/infra/mimibook/node-upgrade/runtime-versions.conf
        chmod 0644 /opt/infra/mimibook/node-upgrade/upgrade-node.py /opt/infra/mimibook/node-upgrade/runtime-versions.conf
        python3 /opt/infra/mimibook/node-upgrade/upgrade-node.py apply'
    ;;
  *) printf 'Usage: upgrade-node.sh [dry-run|apply|status]\n' >&2; exit 2 ;;
esac
