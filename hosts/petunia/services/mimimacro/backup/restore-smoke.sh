#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
case "$MODE" in
  dry-run) echo 'DRY RUN: restore the latest encrypted MimiMacro snapshot under /var/tmp, verify the state bundle, then delete plaintext without changing production.'; exit 0 ;;
  apply) [[ "$CONFIRMATION" == MIMIMACRO-RESTORE-SMOKE-PETUNIA ]] || { echo 'exact confirmation required: MIMIMACRO-RESTORE-SMOKE-PETUNIA' >&2; exit 2; } ;;
  *) echo "usage: $0 [dry-run|apply] [confirmation]" >&2; exit 2 ;;
esac

tailscale ssh root@petunia 'bash -s' <<'REMOTE'
set -euo pipefail
# shellcheck disable=SC1091
source /opt/daisy-apps/mimimacro/restic-backup.env
password_file=/root/.config/restic/password
rclone_config=/root/.config/rclone/rclone.conf
export RESTIC_REPOSITORY="$RESTIC_REPO" RESTIC_PASSWORD_FILE="$password_file" RCLONE_CONFIG="$rclone_config"
systemctl is-active --quiet mimimacro.service
pid=$(systemctl show -p MainPID --value mimimacro.service)
restore=$(mktemp -d /var/tmp/mimimacro-restore-smoke.XXXXXX)
trap 'rm -rf "$restore"' EXIT
snapshot=$(restic snapshots --latest 1 --host petunia --tag mimimacro --json | jq -er '.[0].id')
restic restore "$snapshot" --target "$restore"
bundle="$restore/var/lib/mimimacro-backup/source/mimimacro-state.tar.gz"
/opt/mimimacro/ops/state-bundle.py verify "$bundle" >/dev/null
restic check --read-data-subset=100%
systemctl is-active --quiet mimimacro.service
[[ "$(systemctl show -p MainPID --value mimimacro.service)" == "$pid" ]]
printf 'MimiMacro restore smoke passed for snapshot %s; production remained unchanged.\n' "${snapshot:0:12}"
REMOTE
