#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
case "$MODE" in
  dry-run|apply) ;;
  *) echo "Usage: apply.sh [dry-run|apply]" >&2; exit 2 ;;
esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"

cat <<EOF
Jonquil convergence plan
  mode:          $MODE
  target:        root@jonquil (Tailscale SSH)
  machine:       Daisy / CT 159 / Debian 12
  mirror:        certified Mutagen session from infra #787
  workload:      supervised Mimijob runtime declared by infra #788
  persistent:    PocketBase import and backup deferred to infra #789 and #790
  publication:   svc:mimijob deferred to infra #791
  inventory:     Notion Machines deferred to infra #792
EOF

if [[ "$MODE" == dry-run ]]; then
  "$ROOT/hosts/jonquil/services/mimijob/deploy-live.sh" dry-run
  exit 0
fi

"$ROOT/ops/proxmox/lxc-app-host/provision-host.sh" --host jonquil check
"$ROOT/hosts/jonquil/services/mimijob/deploy-live.sh" apply
