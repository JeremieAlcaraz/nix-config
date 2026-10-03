#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
SCOPE="${2:-full}"
case "$MODE" in dry-run|apply) ;; *) echo "Usage: apply.sh [dry-run|apply] [full|runtime]" >&2; exit 2 ;; esac
case "$SCOPE" in full|runtime) ;; *) echo "Invalid apply scope: $SCOPE" >&2; exit 2 ;; esac
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SERVICE_DIR="$ROOT/hosts/cosmos/services/oss"
ASTER_TASK_SCRIPT="$ROOT/hosts/aster/scripts/pi-task-run.sh"
REMOTE_HOST="${COSMOS_SSH_HOST:-root@cosmos}"
SSH_TRANSPORT="${COSMOS_SSH_TRANSPORT:-tailscale}"

remote() {
  case "$SSH_TRANSPORT" in
    tailscale) tailscale ssh "$REMOTE_HOST" "$@" ;;
    openssh) ssh -o BatchMode=yes -o ConnectTimeout=10 "$REMOTE_HOST" "$@" ;;
    *) echo "Unsupported COSMOS_SSH_TRANSPORT: $SSH_TRANSPORT" >&2; exit 2 ;;
  esac
}

cat <<EOF
Cosmos OSS personal-live apply plan
  mode:          $MODE
  scope:         $SCOPE
  host:          cosmos (CT 127 on Daisy)
  transport:     $SSH_TRANSPORT
  mirror:        /opt/daisy-apps/oss/mirror (Mutagen one-way replica)
  data:          /opt/daisy-apps/oss/data (preserved)
  runtime:       systemd -> Process Compose -> Vite/PocketBase/ops bridge
  ops contract:  hosts/aster/scripts/pi-task-run.sh -> /opt/daisy-apps/oss/ops/infra
  canonical URL: https://host.tailnet.example
  Aster URL:     https://host.tailnet.example

This operation does not create the Mutagen session, move data, change Tailscale, or update Notion.
EOF

if [[ "$SCOPE" == full ]]; then
  RUNTIME_FILE_SOURCE="${HOST_RUNTIME_ENV_FILE:-}" \
    "$ROOT/ops/proxmox/lxc-app-host/runtime-file.sh" --host cosmos --destination /opt/daisy-apps/oss/.env --mode 0600 "$MODE"
  "$ROOT/ops/proxmox/lxc-app-host/restic-setup.sh" --host cosmos --workload oss "$MODE"
else
  echo "Runtime-only: existing environment and backup credentials are preserved; backup preflight is read-only."
  if [[ "$MODE" == apply ]]; then
    remote 'set -eu; test -s /opt/daisy-apps/oss/.env; test -s /root/.config/restic/password; test -s /root/.config/rclone/rclone.conf; command -v restic >/dev/null; command -v rclone >/dev/null; systemctl is-enabled --quiet oss-restic-backup.timer; systemctl is-active --quiet oss-restic-backup.timer' || {
      echo "Runtime deploy refused: environment or backup prerequisites missing; run an explicitly approved full apply from a SOPS-capable operator." >&2
      exit 1
    }
  fi
fi

if [[ "$MODE" == dry-run ]]; then
  cat <<'EOF'
DRY RUN: no remote files, packages, units, processes, data, Mutagen, Tailscale, or Notion state changed.
Apply requires a separately approved command: just host-apply cosmos apply
EOF
  exit 0
fi

command -v tar >/dev/null 2>&1 || { echo "tar is required" >&2; exit 1; }
[[ -f "$ASTER_TASK_SCRIPT" ]] || { echo "missing Aster task script: $ASTER_TASK_SCRIPT" >&2; exit 1; }

tar -C "$SERVICE_DIR" \
  --exclude '.env' --exclude '.env.*' --exclude 'secrets/*.yaml' \
  -czf - . | remote \
  "install -d -m 0755 -o root -g root /opt/daisy-apps/oss && tar --no-same-owner -xzf - -C /opt/daisy-apps/oss && find /opt/daisy-apps/oss -maxdepth 1 -type f -name '*.sh' -exec chmod 0755 {} +"

remote "install -d -m 0755 -o root -g root /opt/daisy-apps/oss/ops/infra/hosts/aster/scripts && cat >/opt/daisy-apps/oss/ops/infra/hosts/aster/scripts/pi-task-run.sh && chmod 0755 /opt/daisy-apps/oss/ops/infra/hosts/aster/scripts/pi-task-run.sh" <"$ASTER_TASK_SCRIPT"

remote "/opt/daisy-apps/oss/apply-runtime.sh"
