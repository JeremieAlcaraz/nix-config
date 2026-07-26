#!/usr/bin/env bash
set -Eeuo pipefail

umask 077

RESTIC_BIN="${RESTIC_BIN:-restic}"
SURREAL_BIN="${SURREAL_BIN:-surreal}"
RESTIC_REPOSITORY="${RESTIC_REPOSITORY:-rclone:gdrive_crocus:mimosa-j12zdotcom-surrealdb}"
RESTIC_PASSWORD_FILE="${RESTIC_PASSWORD_FILE:?RESTIC_PASSWORD_FILE is required}"
RCLONE_CONFIG="${RCLONE_CONFIG:?RCLONE_CONFIG is required}"
RESTORE_ROOT="${RESTORE_ROOT:-/var/tmp/j12zdotcom-surrealdb-smoke}"
SMOKE_PORT="${SMOKE_PORT:-8099}"
SMOKE_NAMESPACE="${SMOKE_NAMESPACE:-smoke}"
SMOKE_DATABASE="${SMOKE_DATABASE:-smoke}"

export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG

SMOKE_SERVER_PID=""

cleanup() {
  local rc=$?
  trap - EXIT INT TERM
  if [[ -n "$SMOKE_SERVER_PID" ]] && kill -0 "$SMOKE_SERVER_PID" 2>/dev/null; then
    kill "$SMOKE_SERVER_PID" 2>/dev/null || true
    wait "$SMOKE_SERVER_PID" 2>/dev/null || true
  fi
  rm -rf "$RESTORE_ROOT"
  exit "$rc"
}
trap cleanup EXIT INT TERM

rm -rf "$RESTORE_ROOT"
mkdir -p "$RESTORE_ROOT"

"$RESTIC_BIN" restore latest --tag j12zdotcom-surrealdb-coherent --target "$RESTORE_ROOT"

export_file="$(find "$RESTORE_ROOT" -type f -name 'j12z-prod.surql' -print -quit)"
manifest_file="$(find "$RESTORE_ROOT" -type f -name manifest.txt -print -quit)"
[[ -s "$export_file" ]]
[[ -s "$manifest_file" ]]

table_defs="$(grep -c '^DEFINE TABLE' "$export_file" || true)"
[[ "$table_defs" -gt 0 ]]

smoke_password="$(head -c 24 /dev/urandom | base64 | tr -d '/+=')"

"$SURREAL_BIN" start --no-banner --log warn \
  --user root --pass "$smoke_password" \
  --bind "127.0.0.1:${SMOKE_PORT}" memory \
  </dev/null >/dev/null 2>&1 &
SMOKE_SERVER_PID=$!

ready=0
for _ in $(seq 1 15); do
  if "$SURREAL_BIN" sql --endpoint "http://127.0.0.1:${SMOKE_PORT}" \
      --username root --password "$smoke_password" \
      --namespace "$SMOKE_NAMESPACE" --database "$SMOKE_DATABASE" \
      <<<'INFO FOR DB;' >/dev/null 2>&1; then
    ready=1
    break
  fi
  sleep 1
done
[[ "$ready" -eq 1 ]] || { echo "ephemeral SurrealDB smoke instance did not become ready" >&2; exit 1; }

"$SURREAL_BIN" import \
  --endpoint "http://127.0.0.1:${SMOKE_PORT}" \
  --username root --password "$smoke_password" \
  --namespace "$SMOKE_NAMESPACE" --database "$SMOKE_DATABASE" \
  "$export_file"

sleep 1
info_json="$("$SURREAL_BIN" sql --endpoint "http://127.0.0.1:${SMOKE_PORT}" \
  --username root --password "$smoke_password" \
  --namespace "$SMOKE_NAMESPACE" --database "$SMOKE_DATABASE" \
  --json <<<'INFO FOR DB;' 2>/dev/null | grep -m1 '^\[')"
table_count="$(grep -o '"DEFINE TABLE' <<<"$info_json" | wc -l | tr -d ' ')"
[[ "$table_count" -gt 0 ]]

echo "restore_export_bytes=$(stat -c '%s' "$export_file" 2>/dev/null || stat -f '%z' "$export_file")"
echo "restore_table_definitions=$table_defs"
echo "restore_table_count=$table_count"
echo "surreal_import=ok"
