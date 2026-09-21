#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
CONFIRM=MIMIMACRO-BACKUP-PETUNIA
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../.." && pwd)"
MANIFEST="$ROOT/hosts/petunia/secrets/petunia.yaml"
case "$MODE" in
  dry-run)
    "$ROOT/ops/proxmox/lxc-app-host/restic-setup.sh" --host petunia --workload mimimacro dry-run
    ;;
  apply)
    [[ "$CONFIRMATION" == "$CONFIRM" ]] || { echo "exact confirmation required: $CONFIRM" >&2; exit 2; }
    [[ -f "$MANIFEST" ]] || { echo "missing encrypted secret manifest: $MANIFEST" >&2; exit 1; }
    password=$(mktemp)
    trap 'rm -f "$password"' EXIT
    chmod 0600 "$password"
    sops -d --output-type json "$MANIFEST" | jq -er '.backup.restic_password' >"$password"
    HOST_RESTIC_PASSWORD_FILE="$password" "$ROOT/ops/proxmox/lxc-app-host/restic-setup.sh" --host petunia --workload mimimacro apply
    ;;
  *) echo "usage: $0 [dry-run|apply] [confirmation]" >&2; exit 2 ;;
esac
