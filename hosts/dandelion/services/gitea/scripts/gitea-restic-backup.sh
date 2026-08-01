#!/usr/bin/env bash
set -Eeuo pipefail

umask 077

RESTIC_BIN="${RESTIC_BIN:-restic}"
RCLONE_BIN="${RCLONE_BIN:-rclone}"
SYSTEMCTL_BIN="${SYSTEMCTL_BIN:-systemctl}"
PG_DUMP_BIN="${PG_DUMP_BIN:-pg_dump}"
CURL_BIN="${CURL_BIN:-curl}"
JQ_BIN="${JQ_BIN:-jq}"
FLOCK_BIN="${FLOCK_BIN:-flock}"
DATE_BIN="${DATE_BIN:-date}"
HOSTNAME_BIN="${HOSTNAME_BIN:-hostname}"
DF_BIN="${DF_BIN:-df}"

RESTIC_REPOSITORY="${RESTIC_REPOSITORY:-rclone:gdrive:gitea-restic}"
RESTIC_PASSWORD_FILE="${RESTIC_PASSWORD_FILE:?RESTIC_PASSWORD_FILE is required}"
RCLONE_CONFIG="${RCLONE_CONFIG:?RCLONE_CONFIG is required}"
RCLONE_PREFLIGHT_TARGET="${RCLONE_PREFLIGHT_TARGET:-gdrive:.gitea-restic-preflight}"
GITEA_STATE_DIR="${GITEA_STATE_DIR:-/var/lib/gitea}"
GITEA_SERVICE="${GITEA_SERVICE:-gitea.service}"
GITEA_HEALTH_URL="${GITEA_HEALTH_URL:-http://127.0.0.1:3000/api/v1/version}"
POSTGRES_DATABASE="${POSTGRES_DATABASE:-gitea}"
POSTGRES_USER="${POSTGRES_USER:-postgres}"
STAGING_ROOT="${STAGING_ROOT:-/var/backups/gitea-restic}"
LOCK_FILE="${LOCK_FILE:-/run/lock/gitea-restic-backup.lock}"
MIN_FREE_KB="${MIN_FREE_KB:-2097152}"
BACKUP_HOST="${BACKUP_HOST:-$($HOSTNAME_BIN)}"
STATUS_DIR="${STATUS_DIR:-/var/lib/gitea-restic-backup}"
METRICS_FILE="${METRICS_FILE:-/var/lib/prometheus-node-exporter-text-files/gitea_restic_backup.prom}"
LAST_SUCCESS_FILE="$STATUS_DIR/last-success-epoch"

export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG

ATTEMPT_EPOCH="$($DATE_BIN +%s)"
RUN_ID="$($DATE_BIN -u +%Y%m%dT%H%M%SZ)"
RUN_DIR="$STAGING_ROOT/current"
PREFLIGHT_FILE=""
GITEA_STOPPED=0
BACKUP_SUCCEEDED=0

log() {
  printf '[%s] %s\n' "$($DATE_BIN -u +'%Y-%m-%dT%H:%M:%SZ')" "$*"
}

restart_gitea() {
  if [[ "$GITEA_STOPPED" -eq 1 ]]; then
    log "starting $GITEA_SERVICE"
    "$SYSTEMCTL_BIN" start "$GITEA_SERVICE"
    GITEA_STOPPED=0
  fi
}

write_metrics() {
  local rc="$1" success=0 last_success=0 tmp
  mkdir -p "$STATUS_DIR" "$(dirname "$METRICS_FILE")"
  chmod 0700 "$STATUS_DIR"
  if [[ "$rc" -eq 0 && "$BACKUP_SUCCEEDED" -eq 1 ]]; then
    success=1
    last_success="$($DATE_BIN +%s)"
    printf '%s\n' "$last_success" >"$LAST_SUCCESS_FILE.tmp"
    chmod 0600 "$LAST_SUCCESS_FILE.tmp"
    mv -f "$LAST_SUCCESS_FILE.tmp" "$LAST_SUCCESS_FILE"
  elif [[ -s "$LAST_SUCCESS_FILE" ]]; then
    read -r last_success <"$LAST_SUCCESS_FILE"
  fi
  [[ "$last_success" =~ ^[0-9]+$ ]] || last_success=0
  tmp="$(mktemp "${METRICS_FILE}.tmp.XXXXXX")"
  cat >"$tmp" <<EOF
# HELP gitea_restic_backup_last_run_success Whether the latest Gitea backup invocation completed coherently.
# TYPE gitea_restic_backup_last_run_success gauge
gitea_restic_backup_last_run_success $success
# HELP gitea_restic_backup_last_attempt_timestamp_seconds Unix timestamp when the latest Gitea backup invocation started.
# TYPE gitea_restic_backup_last_attempt_timestamp_seconds gauge
gitea_restic_backup_last_attempt_timestamp_seconds $ATTEMPT_EPOCH
# HELP gitea_restic_backup_last_success_timestamp_seconds Unix timestamp of the latest locally confirmed coherent Gitea backup.
# TYPE gitea_restic_backup_last_success_timestamp_seconds gauge
gitea_restic_backup_last_success_timestamp_seconds $last_success
EOF
  chmod 0644 "$tmp"
  mv -f "$tmp" "$METRICS_FILE"
}

cleanup() {
  local rc=$?
  trap - EXIT INT TERM
  restart_gitea || rc=1
  [[ -n "$PREFLIGHT_FILE" ]] && rm -f "$PREFLIGHT_FILE"
  rm -rf "$RUN_DIR"
  write_metrics "$rc" || { log "failed to publish backup metrics"; rc=1; }
  if [[ "$rc" -eq 0 && "$BACKUP_SUCCEEDED" -eq 1 ]]; then
    log "coherent Restic snapshot completed"
  else
    log "backup failed with exit code $rc"
  fi
  exit "$rc"
}
trap cleanup EXIT INT TERM

mkdir -p "$(dirname "$LOCK_FILE")" "$STAGING_ROOT"
exec 9>"$LOCK_FILE"
if ! "$FLOCK_BIN" -n 9; then
  log "another Gitea Restic backup is already running"
  exit 75
fi

[[ -d "$GITEA_STATE_DIR" ]] || { log "missing Gitea state directory: $GITEA_STATE_DIR"; exit 1; }
[[ -s "$RESTIC_PASSWORD_FILE" ]] || { log "missing Restic password file"; exit 1; }
[[ -s "$RCLONE_CONFIG" ]] || { log "missing rclone config"; exit 1; }

free_kb="$($DF_BIN -Pk "$STAGING_ROOT" | awk 'NR == 2 { print $4 }')"
if [[ -z "$free_kb" || "$free_kb" -lt "$MIN_FREE_KB" ]]; then
  log "insufficient free space: ${free_kb:-unknown} KiB available, $MIN_FREE_KB KiB required"
  exit 1
fi

log "testing Google Drive read/write access before touching Gitea"
PREFLIGHT_FILE="$(mktemp "$STAGING_ROOT/.preflight.XXXXXX")"
printf 'issue=622\nrun=%s\n' "$RUN_ID" >"$PREFLIGHT_FILE"
preflight_name="dandelion-$RUN_ID-$$.txt"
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
  log "repository is not initialized; initializing it before Gitea downtime"
  "$RESTIC_BIN" init
fi
"$RESTIC_BIN" snapshots --json >/dev/null

coherent_count="$($RESTIC_BIN snapshots --tag gitea-coherent --json | "$JQ_BIN" 'length')"
seed_count="$($RESTIC_BIN snapshots --tag gitea-seed --json | "$JQ_BIN" 'length')"
if [[ "$coherent_count" -eq 0 && "$seed_count" -eq 0 ]]; then
  log "seeding the initial Restic repository while Gitea remains online"
  "$RESTIC_BIN" backup "$GITEA_STATE_DIR" \
    --host "$BACKUP_HOST" \
    --tag gitea-seed \
    --tag issue-622
fi

if ! "$SYSTEMCTL_BIN" is-active --quiet "$GITEA_SERVICE"; then
  log "$GITEA_SERVICE is not active; refusing to create a backup"
  exit 1
fi

rm -rf "$RUN_DIR"
mkdir -p "$RUN_DIR/database"

log "stopping $GITEA_SERVICE for a coherent database/filesystem snapshot"
"$SYSTEMCTL_BIN" stop "$GITEA_SERVICE"
GITEA_STOPPED=1

log "creating PostgreSQL custom-format dump"
if [[ "$POSTGRES_USER" == "postgres" && "$(id -u)" -eq 0 ]]; then
  runuser -u postgres -- "$PG_DUMP_BIN" \
    --format=custom \
    --compress=6 \
    "$POSTGRES_DATABASE" >"$RUN_DIR/database/gitea.dump"
else
  "$PG_DUMP_BIN" \
    --format=custom \
    --compress=6 \
    "$POSTGRES_DATABASE" >"$RUN_DIR/database/gitea.dump"
fi
[[ -s "$RUN_DIR/database/gitea.dump" ]] || { log "PostgreSQL dump is empty"; exit 1; }

cat >"$RUN_DIR/manifest.txt" <<EOF
backup_run=$RUN_ID
backup_host=$BACKUP_HOST
gitea_state_dir=$GITEA_STATE_DIR
postgres_database=$POSTGRES_DATABASE
snapshot_tag=gitea-coherent
EOF

log "creating one coherent Restic snapshot"
"$RESTIC_BIN" backup \
  "$GITEA_STATE_DIR" \
  "$RUN_DIR/database/gitea.dump" \
  "$RUN_DIR/manifest.txt" \
  --host "$BACKUP_HOST" \
  --tag gitea \
  --tag gitea-coherent \
  --tag issue-622

restart_gitea

log "waiting for Gitea HTTP health"
healthy=0
for _ in $(seq 1 30); do
  if "$CURL_BIN" -fsS "$GITEA_HEALTH_URL" >/dev/null; then
    healthy=1
    break
  fi
  sleep 2
done
[[ "$healthy" -eq 1 ]] || { log "Gitea did not become healthy after backup"; exit 1; }

# Seed snapshots are intentionally removed only after a coherent snapshot exists.
mapfile -t seed_ids < <("$RESTIC_BIN" snapshots --tag gitea-seed --json | "$JQ_BIN" -r '.[].id')
if [[ "${#seed_ids[@]}" -gt 0 ]]; then
  log "forgetting temporary seed snapshot metadata"
  "$RESTIC_BIN" forget "${seed_ids[@]}"
fi

"$RESTIC_BIN" snapshots --tag gitea-coherent --latest 1 >/dev/null
BACKUP_SUCCEEDED=1
