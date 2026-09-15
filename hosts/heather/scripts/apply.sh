#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
case "$MODE" in
  dry-run|apply) ;;
  *) echo "Usage: apply.sh [dry-run|apply]" >&2; exit 2 ;;
esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"

cat <<EOF
Heather base convergence plan
  mode:          $MODE
  target:        root@heather (Tailscale SSH)
  machine:       Daisy / CT 158 / Debian 12
  workload:      supervised Mimihome runtime declared by infra #781
  mirror:        active Mutagen session from infra #780
  persistent:    PocketBase migration and backup deferred to infra #782
  publication:   svc:mimihome and Notion deferred to infra #783
EOF

if [[ "$MODE" == dry-run ]]; then
  "$ROOT/hosts/heather/services/mimihome/deploy-live.sh" dry-run
  exit 0
fi

"$ROOT/ops/proxmox/lxc-app-host/provision-host.sh" --host heather check
"$ROOT/hosts/heather/services/mimihome/deploy-live.sh" apply
