# shellcheck shell=bash
set -euo pipefail

BACKUP_DIR="${1:?usage: gitea-backup-cleanup-local BACKUP_DIR RETENTION}"
RETENTION="${2:?usage: gitea-backup-cleanup-local BACKUP_DIR RETENTION}"

if [[ ! "$RETENTION" =~ ^[0-9]+$ ]]; then
  echo "retention must be a non-negative integer: $RETENTION" >&2
  exit 2
fi

if [[ ! -d "$BACKUP_DIR" ]]; then
  echo "backup directory does not exist: $BACKUP_DIR" >&2
  exit 2
fi

shopt -s nullglob

# Backup filenames contain a sortable YYYYMMDD_HHMMSS timestamp. Keep archive
# and checksum as one pair so independent glob ordering cannot orphan either.
archives=("$BACKUP_DIR"/gitea_backup_*.tar.gz)
if ((${#archives[@]} > 0)); then
  mapfile -t archives < <(printf '%s\n' "${archives[@]}" | LC_ALL=C sort -r)

  for ((index = RETENTION; index < ${#archives[@]}; index++)); do
    archive="${archives[$index]}"
    rm -f -- "$archive" "$archive.sha256"
  done
fi

# Remove checksum sidecars whose archive is already absent.
for checksum in "$BACKUP_DIR"/gitea_backup_*.tar.gz.sha256; do
  archive="${checksum%.sha256}"
  if [[ ! -f "$archive" ]]; then
    rm -f -- "$checksum"
  fi
done

# Clean only staging directories. Never use a broad gitea_backup_* rm here:
# that pattern also matches the retained .tar.gz archives and their checksums.
for staging_dir in "$BACKUP_DIR"/gitea_backup_*; do
  if [[ -d "$staging_dir" && ! -L "$staging_dir" ]]; then
    rm -rf -- "$staging_dir"
  fi
done
