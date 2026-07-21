#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-dry-run}"
case "$MODE" in dry-run|apply) ;; *) echo "Usage: apply.sh [dry-run|apply]" >&2; exit 2 ;; esac
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
"$ROOT/hosts/daisy/scripts/app-apply.sh" memos violet "$MODE"
if [[ "$MODE" == dry-run ]]; then
  cat <<'EOF'
DRY RUN: would install Podman, install memos.service, enable/restart it and run the local health check.
No package, image, service or runtime mutation was performed.
EOF
else
  tailscale ssh root@violet 'set -euo pipefail; export DEBIAN_FRONTEND=noninteractive; if ! command -v podman >/dev/null 2>&1; then apt-get update; apt-get install -y --no-install-recommends podman ca-certificates curl; fi; install -m 0644 /opt/daisy-apps/memos/memos.service /etc/systemd/system/memos.service; install -d -m 0755 /opt/daisy-apps/memos/data; systemctl daemon-reload; systemctl enable memos.service; systemctl restart memos.service; /opt/daisy-apps/memos/check.sh'
fi
"$ROOT/ops/proxmox/lxc-app-host/restic-setup.sh" --host violet --workload memos "$MODE"
