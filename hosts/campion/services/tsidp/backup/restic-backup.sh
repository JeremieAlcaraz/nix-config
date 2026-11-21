#!/usr/bin/env bash
set -euo pipefail
umask 077

: "${RESTIC_REPOSITORY:?}" "${RESTIC_PASSWORD_FILE:?}" "${RCLONE_CONFIG:?}" "${BACKUP_SOURCE:?}"
[[ "$RESTIC_REPOSITORY" == rclone:gdrive_capsule:tsidp ]] || { echo "unexpected Restic repository" >&2; exit 2; }
[[ -s "$RESTIC_PASSWORD_FILE" && -s "$RCLONE_CONFIG" ]] || { echo "missing backup credentials" >&2; exit 1; }
export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG

/usr/local/libexec/tsidp-prepare-backup-source
[[ -s "$BACKUP_SOURCE/SHA256SUMS" ]]

restic backup "$BACKUP_SOURCE" --host campion --tag tsidp --tag campion --quiet
latest="$(restic snapshots --latest 1 --host campion --tag tsidp --json)"
snapshot="$(jq -er '.[0].id' <<<"$latest")"
restic forget --host campion --tag tsidp \
  --keep-daily "${KEEP_DAILY:-7}" --keep-weekly "${KEEP_WEEKLY:-4}" --keep-monthly "${KEEP_MONTHLY:-6}" \
  --prune --quiet

state=/var/lib/tsidp-backup/last-success.json
jq -n --arg id "$snapshot" --arg finished_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '{id:$id,finished_at:$finished_at}' > "$state.tmp"
mv -f "$state.tmp" "$state"
printf 'tsidp encrypted snapshot %s completed\n' "${snapshot:0:12}"
