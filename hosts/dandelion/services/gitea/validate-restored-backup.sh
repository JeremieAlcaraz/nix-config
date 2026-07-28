#!/usr/bin/env bash
set -euo pipefail

ROOT="${1:?Usage: validate-restored-backup.sh RESTORE_ROOT SMOKE_DATABASE}"
SMOKE_DATABASE="${2:?Usage: validate-restored-backup.sh RESTORE_ROOT SMOKE_DATABASE}"
INSTALL_BIN="${INSTALL_BIN:-install}"

case "$SMOKE_DATABASE" in
  dandelion_cert_[a-f0-9]*) ;;
  *) echo "unsafe smoke database name: $SMOKE_DATABASE" >&2; exit 1 ;;
esac

state_dir="$ROOT/var/lib/gitea"
dump_file="$(find "$ROOT" -type f -path '*/database/gitea.dump' -print -quit)"
manifest_file="$(find "$ROOT" -type f -name manifest.txt -print -quit)"

[[ -d "$state_dir/repositories" ]]
[[ -d "$state_dir/data" ]]
[[ -s "$dump_file" ]]
[[ -s "$manifest_file" ]]
pg_restore --list "$dump_file" >/dev/null

repo_count="$(find "$state_dir/repositories" -type d -name '*.git' | wc -l | tr -d ' ')"
file_count="$(find "$state_dir" -type f | wc -l | tr -d ' ')"
[[ "$repo_count" -gt 0 ]]
[[ "$file_count" -gt 0 ]]

owned_dump="$(mktemp /var/tmp/dandelion-cert-dump.XXXXXX)"
cleanup() {
  local rc=$?
  runuser -u postgres -- dropdb --if-exists "$SMOKE_DATABASE" >/dev/null 2>&1 || true
  rm -f "$owned_dump"
  exit "$rc"
}
trap cleanup EXIT

"$INSTALL_BIN" -o postgres -g postgres -m 0400 "$dump_file" "$owned_dump"
runuser -u postgres -- dropdb --if-exists "$SMOKE_DATABASE" >/dev/null 2>&1 || true
runuser -u postgres -- createdb "$SMOKE_DATABASE"
runuser -u postgres -- pg_restore --exit-on-error --no-owner --no-privileges --dbname="$SMOKE_DATABASE" "$owned_dump"
table_count="$(runuser -u postgres -- psql -d "$SMOKE_DATABASE" -Atqc "select count(*) from pg_catalog.pg_tables where schemaname = 'public';")"
[[ "$table_count" -gt 0 ]]

printf 'status=ok\n'
printf 'restore_file_count=%s\n' "$file_count"
printf 'restore_repository_count=%s\n' "$repo_count"
printf 'database_restore_tables=%s\n' "$table_count"
printf 'pg_restore_list=ok\n'
