#!/usr/bin/env bash
set -euo pipefail

RESTIC_REPOSITORY="${HYACINTH_RESTIC_REPOSITORY:-rclone:gdrive_backup:hermes-hyacinth-runtime}"
RESTIC_PASSWORD_FILE="${HYACINTH_RESTIC_PASSWORD_FILE:-~/code/agents/harness/hermes-runtime/.restic-password}"

log() { printf '[hyacinth-backup-check] %s\n' "$*"; }
fail() { printf '[hyacinth-backup-check] ERROR: %s\n' "$*" >&2; exit 1; }

command -v restic >/dev/null || fail "restic is required"
[[ -f "$RESTIC_PASSWORD_FILE" ]] || fail "missing Restic password file: $RESTIC_PASSWORD_FILE"

export RESTIC_REPOSITORY
export RESTIC_PASSWORD_FILE

log "repository=$RESTIC_REPOSITORY"
restic snapshots --tag hermes --tag hyacinth --tag runtime
