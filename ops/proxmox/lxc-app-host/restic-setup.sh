#!/usr/bin/env bash
set -euo pipefail

usage() {
  echo "Usage: restic-setup.sh --host NAME --workload NAME [dry-run|apply]" >&2
}

HOST=""
WORKLOAD=""
MODE="dry-run"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --host) HOST="${2:?missing host}"; shift 2 ;;
    --workload) WORKLOAD="${2:?missing workload}"; shift 2 ;;
    dry-run|apply) MODE="$1"; shift ;;
    --help|-h) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage; exit 2 ;;
  esac
done

[[ "$HOST" =~ ^[a-z][a-z0-9-]*$ ]] || { echo "invalid host" >&2; exit 2; }
[[ "$WORKLOAD" =~ ^[a-z][a-z0-9-]*$ ]] || { echo "invalid workload" >&2; exit 2; }
ROOT="${INFRA_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
CONFIG="$ROOT/hosts/$HOST/services/$WORKLOAD/backup/config.yaml"
RUNTIME_FILE="${LXC_RUNTIME_FILE_HELPER:-$ROOT/ops/proxmox/lxc-app-host/runtime-file.sh}"
ROLLOUT="${LXC_RCLONE_ROLLOUT_HELPER:-$ROOT/hosts/daisy/scripts/restic-rclone-rollout.sh}"
INSTALL="${LXC_RESTIC_INSTALL_HELPER:-$ROOT/hosts/daisy/scripts/app-restic-install.sh}"

command -v yq >/dev/null 2>&1 || { echo "yq is required" >&2; exit 1; }
[[ -f "$CONFIG" ]] || { echo "missing backup config: $CONFIG" >&2; exit 1; }

SOURCE="$(yq -r '.source' "$CONFIG")"
REPOSITORY="$(yq -r '.repository' "$CONFIG")"
SCHEDULE="$(yq -r '.schedule' "$CONFIG")"
PRE_BACKUP="$(yq -r '.pre_backup // .consistency.pre_backup // ""' "$CONFIG")"
[[ "$SOURCE" == /* ]] || { echo "backup source must be absolute" >&2; exit 1; }
[[ -z "$PRE_BACKUP" || "$PRE_BACKUP" == /* ]] || { echo "pre_backup must be an absolute remote path" >&2; exit 1; }
[[ "$REPOSITORY" == "rclone:gdrive_capsule:$WORKLOAD" ]] || { echo "unexpected backup repository: $REPOSITORY" >&2; exit 1; }
[[ -n "$SCHEDULE" && "$SCHEDULE" != null ]] || { echo "missing backup schedule" >&2; exit 1; }

cat <<EOF
Restic convergence plan
  host/workload: $HOST / $WORKLOAD
  source:        $SOURCE
  repository:    $REPOSITORY
  schedule:      $SCHEDULE
  pre-backup:    ${PRE_BACKUP:-none}
EOF

RUNTIME_FILE_SOURCE="${HOST_RESTIC_PASSWORD_FILE:-}" \
  "$RUNTIME_FILE" --host "$HOST" --destination /root/.config/restic/password --mode 0600 "$MODE"
if [[ "$MODE" == apply ]]; then
  tailscale ssh "root@$HOST" 'if ! command -v restic >/dev/null 2>&1; then export DEBIAN_FRONTEND=noninteractive; apt-get update; apt-get install -y --no-install-recommends restic; fi'
fi
"$ROLLOUT" "$HOST" "$MODE"
RESTIC_PRE_BACKUP="$PRE_BACKUP" \
  "$INSTALL" "$WORKLOAD" "$HOST" "$SOURCE" "$REPOSITORY" "$SCHEDULE" "$MODE"

if [[ "$MODE" == apply ]]; then
  printf 'Restic configuration converged: %s / %s\n' "$HOST" "$WORKLOAD"
fi
