#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-dry-run}"
case "$MODE" in dry-run|apply) ;; *) echo "Usage: apply.sh [dry-run|apply]" >&2; exit 2 ;; esac
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
"$ROOT/hosts/daisy/scripts/garage-bootstrap.sh" "$MODE"
"$ROOT/hosts/daisy/scripts/garage-render-secrets.sh" "$MODE"
if [[ "$MODE" == dry-run ]]; then
  cat <<'EOF'
DRY RUN: would preserve the Garage Podman exception and existing data, install
and enable garage.service plus the native thumbnail reconciliation worker, start
them only when restored data exists, then install the declared Restic timer. No
runtime, secret or data mutation was performed.
EOF
else
  ssh -o BatchMode=yes root@daisy "pct exec 120 -- systemctl enable garage.service garage-thumbnail-worker.service; if pct exec 120 -- sh -c 'test -n \"\$(find /opt/daisy-apps/garage/data -mindepth 1 -print -quit)\"'; then pct exec 120 -- systemctl restart garage.service; pct exec 120 -- systemctl restart garage-thumbnail-worker.service; pct exec 120 -- /opt/daisy-apps/garage/check.sh; else echo 'Garage data is empty: restore is required before service start'; fi"
fi
"$ROOT/ops/proxmox/lxc-app-host/restic-setup.sh" --host lotus --workload garage "$MODE"
