#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-dry-run}"
case "$MODE" in dry-run|apply) ;; *) echo "Usage: apply.sh [dry-run|apply]" >&2; exit 2 ;; esac
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SERVICE_DIR="$ROOT/hosts/tulip/services/gitea-large-runner"
REMOTE_DIR="/root/runners/gitea-large-runner"

RUNTIME_FILE_SOURCE="${HOST_RUNTIME_ENV_FILE:-}" \
  "$ROOT/ops/proxmox/lxc-app-host/runtime-file.sh" \
  --host tulip --destination "$REMOTE_DIR/runner.env" --mode 0400 "$MODE"

if [[ "$MODE" == dry-run ]]; then
  cat <<EOF
DRY RUN: converge the native Tulip Gitea Actions runner
  source:      $SERVICE_DIR
  destination: root@tulip:$REMOTE_DIR
  binary:      pinned act_runner from install-act-runner.sh
  service:     gitea-large-runner.service
  registration: reuse data/.runner; register only when absent
No SSH connection, download, registration or service mutation was performed.
EOF
  exit 0
fi

[[ -d "$SERVICE_DIR" ]] || { echo "missing runner declaration: $SERVICE_DIR" >&2; exit 1; }
tar --exclude='./secrets' -C "$SERVICE_DIR" -cf - . | \
  tailscale ssh root@tulip "mkdir -p '$REMOTE_DIR'; tar -C '$REMOTE_DIR' -xf -"

tailscale ssh root@tulip "set -euo pipefail; cd '$REMOTE_DIR'; chmod 0755 install-act-runner.sh check-memory-available.sh podman-build-safety-note.sh; ./install-act-runner.sh; install -m 0644 config.yaml.template config.yaml; install -m 0644 gitea-large-runner.service /etc/systemd/system/gitea-large-runner.service; systemctl daemon-reload; systemctl enable gitea-large-runner.service; systemctl restart gitea-large-runner.service; systemctl is-active --quiet gitea-large-runner.service"

printf 'Tulip runner convergence complete; registration state was preserved when present\n'
