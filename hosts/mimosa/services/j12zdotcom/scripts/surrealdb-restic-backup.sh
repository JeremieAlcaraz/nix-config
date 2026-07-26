#!/usr/bin/env bash
set -Eeuo pipefail

umask 077

RESTIC_BIN="${RESTIC_BIN:-restic}"
RCLONE_BIN="${RCLONE_BIN:-rclone}"
SURREAL_BIN="${SURREAL_BIN:-surreal}"
SYSTEMCTL_BIN="${SYSTEMCTL_BIN:-systemctl}"
DATE_BIN="${DATE_BIN:-date}"
HOSTNAME_BIN="${HOSTNAME_BIN:-hostname}"
DF_BIN="${DF_BIN:-df}"
FLOCK_BIN="${FLOCK_BIN:-flock}"

RESTIC_REPOSITORY="${RESTIC_REPOSITORY:-rclone:gdrive_crocus:mimosa-j12zdotcom-surrealdb}"
RESTIC_PASSWORD_FILE="${RESTIC_PASSWORD_FILE:?RESTIC_PASSWORD_FILE is required}"
RCLONE_CONFIG="${RCLONE_CONFIG:?RCLONE_CONFIG is required}"
RCLONE_PREFLIGHT_TARGET="${RCLONE_PREFLIGHT_TARGET:-gdrive_crocus:.mimosa-j12zdotcom-surrealdb-preflight}"

SURREAL_ENDPOINT="${SURREAL_ENDPOINT:-http://127.0.0.1:8000}"
# Reuse the exact credentials/namespace/database that j12zdotcom-surrealdb.service
# itself uses (DATABASE_* from /run/j12zdotcom/prod.env and the SOPS-managed
# secret env file), so this backup never duplicates a secret of its own.
SURREAL_USER="${DATABASE_USER:?DATABASE_USER is required}"
SURREAL_PASS="${DATABASE_PASSWORD:?DATABASE_PASSWORD is required}"
SURREAL_NAMESPACE="${DATABASE_NAMESPACE:?DATABASE_NAMESPACE is required}"
SURREAL_DATABASE="${DATABASE_NAME:?DATABASE_NAME is required}"
SURREAL_SERVICE="${SURREAL_SERVICE:-j12zdotcom-surrealdb.service}"

STAGING_ROOT="${STAGING_ROOT:-/var/backups/j12zdotcom-surrealdb-restic}"
LOCK_FILE="${LOCK_FILE:-/run/lock/j12zdotcom-surrealdb-restic-backup.lock}"
MIN_FREE_KB="${MIN_FREE_KB:-1048576}"
BACKUP_HOST="${BACKUP_HOST:-$($HOSTNAME_BIN)}"

export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG

RUN_ID="$($DATE_BIN -u +%Y%m%dT%H%M%SZ)"
RUN_DIR="$STAGING_ROOT/current"
PREFLIGHT_FILE=""
BACKUP_SUCCEEDED=0

log() {
  printf '[%s] %s\n' "$($DATE_BIN -u +'%Y-%m-%dT%H:%M:%SZ')" "$*"
}

cleanup() {
  local rc=$?
  trap - EXIT INT TERM
  [[ -n "$PREFLIGHT_FILE" ]] && rm -f "$PREFLIGHT_FILE"
  rm -rf "$RUN_DIR"
  if [[ "$rc" -eq 0 && "$BACKUP_SUCCEEDED" -eq 1 ]]; then
    log "coherent SurrealDB Restic snapshot completed"
  else
    log "backup failed with exit code $rc"
  fi
  exit "$rc"
}
trap cleanup EXIT INT TERM

mkdir -p "$(dirname "$LOCK_FILE")" "$STAGING_ROOT"
exec 9>"$LOCK_FILE"
if ! "$FLOCK_BIN" -n 9; then
  log "another j12zdotcom SurrealDB Restic backup is already running"
  exit 75
fi

[[ -s "$RESTIC_PASSWORD_FILE" ]] || { log "missing Restic password file"; exit 1; }
[[ -s "$RCLONE_CONFIG" ]] || { log "missing rclone config"; exit 1; }

free_kb="$($DF_BIN -Pk "$STAGING_ROOT" | awk 'NR == 2 { print $4 }')"
if [[ -z "$free_kb" || "$free_kb" -lt "$MIN_FREE_KB" ]]; then
  log "insufficient free space: ${free_kb:-unknown} KiB available, $MIN_FREE_KB KiB required"
  exit 1
fi

log "testing Google Drive read/write access before exporting SurrealDB"
PREFLIGHT_FILE="$(mktemp "$STAGING_ROOT/.preflight.XXXXXX")"
printf 'issue=641\nrun=%s\n' "$RUN_ID" >"$PREFLIGHT_FILE"
preflight_name="mimosa-$RUN_ID-$$.txt"
"$RCLONE_BIN" copyto "$PREFLIGHT_FILE" "$RCLONE_PREFLIGHT_TARGET/$preflight_name" --config "$RCLONE_CONFIG"
"$RCLONE_BIN" lsf "$RCLONE_PREFLIGHT_TARGET" --config "$RCLONE_CONFIG" --max-depth 1 | grep -Fx "$preflight_name" >/dev/null
"$RCLONE_BIN" deletefile "$RCLONE_PREFLIGHT_TARGET/$preflight_name" --config "$RCLONE_CONFIG"
if ! "$RCLONE_BIN" rmdir "$RCLONE_PREFLIGHT_TARGET" --config "$RCLONE_CONFIG"; then
  log "warning: remote preflight directory could not be removed; continuing because the probe file was deleted"
fi
rm -f "$PREFLIGHT_FILE"
PREFLIGHT_FILE=""

log "opening Restic repository"
if ! "$RESTIC_BIN" cat config >/dev/null 2>&1; then
  log "repository is not initialized; initializing it"
  "$RESTIC_BIN" init
fi
"$RESTIC_BIN" snapshots --json >/dev/null

if ! "$SYSTEMCTL_BIN" is-active --quiet "$SURREAL_SERVICE"; then
  log "$SURREAL_SERVICE is not active; refusing to create a backup"
  exit 1
fi

rm -rf "$RUN_DIR"
mkdir -p "$RUN_DIR"

log "exporting SurrealDB namespace=$SURREAL_NAMESPACE database=$SURREAL_DATABASE (hot export, no downtime)"
"$SURREAL_BIN" export \
  --endpoint "$SURREAL_ENDPOINT" \
  --username "$SURREAL_USER" \
  --password "$SURREAL_PASS" \
  --namespace "$SURREAL_NAMESPACE" \
  --database "$SURREAL_DATABASE" \
  "$RUN_DIR/j12z-prod.surql"
[[ -s "$RUN_DIR/j12z-prod.surql" ]] || { log "SurrealDB export is empty"; exit 1; }

cat >"$RUN_DIR/manifest.txt" <<EOF
backup_run=$RUN_ID
backup_host=$BACKUP_HOST
surreal_endpoint=$SURREAL_ENDPOINT
surreal_namespace=$SURREAL_NAMESPACE
surreal_database=$SURREAL_DATABASE
snapshot_tag=j12zdotcom-surrealdb-coherent
EOF

log "creating Restic snapshot of the SurrealQL export"
"$RESTIC_BIN" backup \
  "$RUN_DIR/j12z-prod.surql" \
  "$RUN_DIR/manifest.txt" \
  --host "$BACKUP_HOST" \
  --tag j12zdotcom \
  --tag j12zdotcom-surrealdb-coherent \
  --tag issue-641

"$RESTIC_BIN" snapshots --tag j12zdotcom-surrealdb-coherent --latest 1 >/dev/null
BACKUP_SUCCEEDED=1
