#!/usr/bin/env bash
set -Eeuo pipefail

umask 077

RESTIC_BIN="${RESTIC_BIN:-restic}"
PG_RESTORE_BIN="${PG_RESTORE_BIN:-pg_restore}"
CREATEDB_BIN="${CREATEDB_BIN:-createdb}"
DROPDB_BIN="${DROPDB_BIN:-dropdb}"
PSQL_BIN="${PSQL_BIN:-psql}"
RESTIC_REPOSITORY="${RESTIC_REPOSITORY:-rclone:gdrive:gitea-restic}"
RESTIC_PASSWORD_FILE="${RESTIC_PASSWORD_FILE:?RESTIC_PASSWORD_FILE is required}"
RCLONE_CONFIG="${RCLONE_CONFIG:?RCLONE_CONFIG is required}"
RESTORE_ROOT="${RESTORE_ROOT:-/var/tmp/gitea-restic-smoke}"
SMOKE_DATABASE="${SMOKE_DATABASE:-}"
database_dump_copy=""

export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG

cleanup() {
  local rc=$?
  trap - EXIT INT TERM
  if [[ -n "$SMOKE_DATABASE" ]]; then
    runuser -u postgres -- "$DROPDB_BIN" --if-exists "$SMOKE_DATABASE" >/dev/null 2>&1 || true
  fi
  [[ -z "$database_dump_copy" ]] || rm -f "$database_dump_copy"
  rm -rf "$RESTORE_ROOT"
  exit "$rc"
}
trap cleanup EXIT INT TERM

case "$SMOKE_DATABASE" in
  '' ) ;;
  gitea|postgres|template0|template1 )
    echo "unsafe smoke database name: $SMOKE_DATABASE" >&2
    exit 1
    ;;
esac

rm -rf "$RESTORE_ROOT"
mkdir -p "$RESTORE_ROOT"

"$RESTIC_BIN" restore latest --tag gitea-coherent --target "$RESTORE_ROOT"

state_dir="$RESTORE_ROOT/var/lib/gitea"
[[ -d "$state_dir/repositories" ]]
[[ -d "$state_dir/data" ]]

dump_file="$(find "$RESTORE_ROOT" -type f -path '*/database/gitea.dump' -print -quit)"
manifest_file="$(find "$RESTORE_ROOT" -type f -name manifest.txt -print -quit)"
[[ -s "$dump_file" ]]
[[ -s "$manifest_file" ]]

"$PG_RESTORE_BIN" --list "$dump_file" >/dev/null
find "$state_dir/repositories" -type d -name '*.git' -print -quit | grep -q .

if [[ -n "$SMOKE_DATABASE" ]]; then
  database_dump_copy="$(mktemp /var/tmp/gitea-restic-dump.XXXXXX)"
  install -o postgres -g postgres -m 0400 "$dump_file" "$database_dump_copy"
  runuser -u postgres -- "$DROPDB_BIN" --if-exists "$SMOKE_DATABASE" >/dev/null 2>&1 || true
  runuser -u postgres -- "$CREATEDB_BIN" "$SMOKE_DATABASE"
  runuser -u postgres -- "$PG_RESTORE_BIN" --exit-on-error --no-owner --no-privileges --dbname="$SMOKE_DATABASE" "$database_dump_copy"
  table_count="$(runuser -u postgres -- "$PSQL_BIN" -d "$SMOKE_DATABASE" -Atqc "select count(*) from pg_catalog.pg_tables where schemaname = 'public';")"
  [[ "$table_count" -gt 0 ]]
  echo "database_restore_tables=$table_count"
fi

file_count="$(find "$state_dir" -type f | wc -l | tr -d ' ')"
repo_count="$(find "$state_dir/repositories" -type d -name '*.git' | wc -l | tr -d ' ')"
echo "restore_file_count=$file_count"
echo "restore_repository_count=$repo_count"
echo "pg_restore_list=ok"
