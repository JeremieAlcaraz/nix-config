#!/usr/bin/env bash
set -euo pipefail
set +x

: "${SURREAL_BIN:?missing SURREAL_BIN}"
: "${CURL_BIN:=curl}"
: "${TIMEOUT_BIN:=timeout}"
: "${SOURCE_PORT:=18177}"
: "${TARGET_PORT:=18178}"

if [[ ! -x "$SURREAL_BIN" ]]; then
  echo "ERROR: SurrealDB CLI is not executable" >&2
  exit 1
fi
if [[ "$SOURCE_PORT" == "$TARGET_PORT" ]]; then
  echo "ERROR: source and target ports must differ" >&2
  exit 1
fi

workdir="$(mktemp -d)"
source_pid=""
target_pid=""
cleanup() {
  for pid in "$source_pid" "$target_pid"; do
    if [[ -n "$pid" ]]; then
      kill "$pid" >/dev/null 2>&1 || true
      wait "$pid" >/dev/null 2>&1 || true
    fi
  done
  rm -rf "$workdir"
}
trap cleanup EXIT
chmod 0700 "$workdir"

root_user="root"
root_password="Issue677EphemeralRoot_1234567890"
namespace="issue_677"
source_database="source"
target_database="target"
source_endpoint="http://127.0.0.1:${SOURCE_PORT}"
target_endpoint="http://127.0.0.1:${TARGET_PORT}"

start_instance() {
  local port="$1" log_file="$2"
  env SURREAL_USER="$root_user" SURREAL_PASS="$root_password" \
    "$SURREAL_BIN" start \
    --no-banner \
    --log error \
    --bind "127.0.0.1:${port}" \
    memory >"$log_file" 2>&1 &
  STARTED_PID=$!
}

wait_for_health() {
  local endpoint="$1"
  for _ in $(seq 1 30); do
    if "$TIMEOUT_BIN" 2 "$CURL_BIN" -fsS "$endpoint/health" >/dev/null 2>&1; then
      return 0
    fi
    sleep 1
  done
  echo "ERROR: ephemeral SurrealDB did not become healthy" >&2
  return 1
}

sql() {
  local endpoint="$1" database="$2" query="$3"
  printf '%s\n' "$query" | env \
    SURREAL_USER="$root_user" \
    SURREAL_PASS="$root_password" \
    SURREAL_AUTH_LEVEL=root \
    SURREAL_NAMESPACE="$namespace" \
    SURREAL_DATABASE="$database" \
    SURREAL_LOG=error \
    "$TIMEOUT_BIN" 30 "$SURREAL_BIN" sql \
      --endpoint "$endpoint" \
      --json \
      --hide-welcome
}

start_instance "$SOURCE_PORT" "$workdir/source.log"
source_pid="$STARTED_PID"
start_instance "$TARGET_PORT" "$workdir/target.log"
target_pid="$STARTED_PID"
wait_for_health "$source_endpoint"
wait_for_health "$target_endpoint"

sql "$source_endpoint" "$source_database" \
  "DEFINE TABLE issue_677_smoke SCHEMAFULL; DEFINE FIELD label ON TABLE issue_677_smoke TYPE string; CREATE issue_677_smoke:probe SET label = 'synthetic-roundtrip'; DEFINE TABLE issue_677_unrelated SCHEMALESS; CREATE issue_677_unrelated:probe SET marker = 'must-not-export';" \
  >"$workdir/seed-result.json"

env \
  SURREAL_USER="$root_user" \
  SURREAL_PASS="$root_password" \
  SURREAL_AUTH_LEVEL=root \
  SURREAL_NAMESPACE="$namespace" \
  SURREAL_DATABASE="$source_database" \
  SURREAL_LOG=error \
  "$TIMEOUT_BIN" 30 "$SURREAL_BIN" export \
    --endpoint "$source_endpoint" \
    --only \
    --users false \
    --accesses false \
    --params false \
    --functions false \
    --analyzers false \
    --tables issue_677_smoke \
    --versions false \
    --records true \
    "$workdir/export.surql"

chmod 0600 "$workdir/export.surql"
grep -Fq 'OPTION IMPORT' "$workdir/export.surql"
grep -Fq 'issue_677_smoke' "$workdir/export.surql"
grep -Fq 'synthetic-roundtrip' "$workdir/export.surql"
if grep -Fq 'issue_677_unrelated' "$workdir/export.surql"; then
  echo "ERROR: scoped export included the unrelated table" >&2
  exit 1
fi
if grep -Fq "$root_password" "$workdir/export.surql"; then
  echo "ERROR: ephemeral credential leaked into export" >&2
  exit 1
fi

"$TIMEOUT_BIN" 30 "$SURREAL_BIN" validate "$workdir/export.surql" >/dev/null

env \
  SURREAL_USER="$root_user" \
  SURREAL_PASS="$root_password" \
  SURREAL_AUTH_LEVEL=root \
  SURREAL_NAMESPACE="$namespace" \
  SURREAL_DATABASE="$target_database" \
  SURREAL_LOG=error \
  "$TIMEOUT_BIN" 30 "$SURREAL_BIN" import \
    --endpoint "$target_endpoint" \
    "$workdir/export.surql" >/dev/null

roundtrip="$(sql "$target_endpoint" "$target_database" \
  "SELECT label FROM issue_677_smoke:probe; RETURN (INFO FOR DATABASE).tables.issue_677_unrelated;")"
if [[ "$roundtrip" != *'synthetic-roundtrip'* ]]; then
  echo "ERROR: imported synthetic record was not found" >&2
  exit 1
fi
if [[ "$roundtrip" != *'null'* && "$roundtrip" != *'NONE'* ]]; then
  echo "ERROR: unrelated table unexpectedly exists in target database" >&2
  exit 1
fi

printf 'Surrealist import/export smoke passed: synthetic scoped round-trip, no production data\n'
