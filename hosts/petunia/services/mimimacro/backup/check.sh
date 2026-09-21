#!/usr/bin/env bash
set -euo pipefail

tailscale ssh root@petunia 'bash -s' <<'REMOTE'
set -euo pipefail
# shellcheck disable=SC1091
source /opt/daisy-apps/mimimacro/restic-backup.env
password_file=/root/.config/restic/password
rclone_config=/root/.config/rclone/rclone.conf
export RESTIC_REPOSITORY="$RESTIC_REPO" RESTIC_PASSWORD_FILE="$password_file" RCLONE_CONFIG="$rclone_config"
[[ "$RESTIC_REPOSITORY" == rclone:gdrive_capsule:mimimacro ]]
[[ "$RESTIC_SOURCE" == /var/lib/mimimacro-backup/source ]]
[[ "$(stat -c %a "$RESTIC_PASSWORD_FILE")" == 600 ]]
[[ "$(stat -c %a "$RCLONE_CONFIG")" == 600 ]]
systemctl is-active --quiet mimimacro.service
systemctl is-enabled --quiet mimimacro-restic-backup.timer
systemctl is-active --quiet mimimacro-restic-backup.timer
[[ "$(systemctl show -p Result --value mimimacro-restic-backup.service)" == success ]]
[[ -s /var/lib/mimimacro-backup/source/mimimacro-state.tar.gz ]]
/opt/mimimacro/ops/state-bundle.py verify /var/lib/mimimacro-backup/source/mimimacro-state.tar.gz >/dev/null
restic snapshots --latest 1 --host petunia --tag mimimacro --json | jq -e 'length == 1 and .[0].id != null' >/dev/null
REMOTE
printf '%s\n' 'Petunia encrypted MimiMacro backup, timer and latest snapshot checks passed.'
