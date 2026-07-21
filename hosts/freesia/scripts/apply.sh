#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-dry-run}"
case "$MODE" in dry-run|apply) ;; *) echo "Usage: apply.sh [dry-run|apply]" >&2; exit 2 ;; esac
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"

RUNTIME_FILE_SOURCE="${HOST_RUNTIME_ENV_FILE:-}" \
  "$ROOT/ops/proxmox/lxc-app-host/runtime-file.sh" \
  --host freesia --destination /opt/daisy-apps/dashboard/.env --mode 0600 "$MODE"
"$ROOT/hosts/daisy/scripts/app-apply.sh" dashboard freesia "$MODE"

if [[ "$MODE" == dry-run ]]; then
  cat <<'EOF'
DRY RUN: would preserve the Homarr Podman exception, install Podman when absent,
install dashboard.service, preserve appdata, restart the service and run its check.
No package, image, service, secret or data mutation was performed.
EOF
else
  tailscale ssh root@freesia 'set -euo pipefail; export DEBIAN_FRONTEND=noninteractive; if ! command -v podman >/dev/null 2>&1; then apt-get update; apt-get install -y --no-install-recommends podman ca-certificates curl; fi; install -d -m 0755 /opt/daisy-apps/dashboard/appdata; install -m 0644 /opt/daisy-apps/dashboard/dashboard.service /etc/systemd/system/dashboard.service; systemctl daemon-reload; systemctl enable dashboard.service; systemctl restart dashboard.service; /opt/daisy-apps/dashboard/check.sh'
fi

"$ROOT/ops/proxmox/lxc-app-host/restic-setup.sh" --host freesia --workload dashboard "$MODE"
