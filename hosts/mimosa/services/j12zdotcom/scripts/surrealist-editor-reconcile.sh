#!/usr/bin/env bash
set -euo pipefail
set +x

: "${SURREAL_BIN:?missing SURREAL_BIN}"
: "${TIMEOUT_BIN:=timeout}"
: "${SURREAL_ENDPOINT:=http://127.0.0.1:8000}"
: "${SURREAL_NAMESPACE:=prod}"
: "${SURREAL_DATABASE:=j12z}"
: "${DATABASE_USER:=root}"
: "${DATABASE_PASSWORD:?missing DATABASE_PASSWORD}"
: "${EDITOR_USERNAME:=surrealist_editor}"
: "${EDITOR_PASSWORD_FILE:?missing EDITOR_PASSWORD_FILE}"

if [[ ! -x "$SURREAL_BIN" ]]; then
  echo "ERROR: SurrealDB CLI is not executable" >&2
  exit 1
fi
if [[ ! -r "$EDITOR_PASSWORD_FILE" ]]; then
  echo "ERROR: editor password credential is not readable" >&2
  exit 1
fi
if [[ ! "$EDITOR_USERNAME" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
  echo "ERROR: invalid editor username" >&2
  exit 1
fi

editor_password="$(<"$EDITOR_PASSWORD_FILE")"
if [[ ! "$editor_password" =~ ^[A-Za-z0-9_-]{32,128}$ ]]; then
  echo "ERROR: editor password must be a 32-128 character URL-safe secret" >&2
  exit 1
fi

result_file="$(mktemp)"
trap 'rm -f "$result_file"' EXIT
chmod 0600 "$result_file"

query="DEFINE USER OVERWRITE ${EDITOR_USERNAME} ON DATABASE PASSWORD '${editor_password}' ROLES EDITOR DURATION FOR TOKEN 1h, FOR SESSION 12h COMMENT 'Browser-only J12Z Surrealist editor';"

printf '%s\n' "$query" | env \
  SURREAL_USER="$DATABASE_USER" \
  SURREAL_PASS="$DATABASE_PASSWORD" \
  SURREAL_AUTH_LEVEL=root \
  SURREAL_NAMESPACE="$SURREAL_NAMESPACE" \
  SURREAL_DATABASE="$SURREAL_DATABASE" \
  SURREAL_LOG=error \
  "$TIMEOUT_BIN" 30 "$SURREAL_BIN" sql \
    --endpoint "$SURREAL_ENDPOINT" \
    --json \
    --hide-welcome >"$result_file" 2>&1

verification="$(printf 'RETURN true;\n' | env \
  SURREAL_USER="$EDITOR_USERNAME" \
  SURREAL_PASS="$editor_password" \
  SURREAL_AUTH_LEVEL=database \
  SURREAL_NAMESPACE="$SURREAL_NAMESPACE" \
  SURREAL_DATABASE="$SURREAL_DATABASE" \
  SURREAL_LOG=error \
  "$TIMEOUT_BIN" 30 "$SURREAL_BIN" sql \
    --endpoint "$SURREAL_ENDPOINT" \
    --json \
    --hide-welcome 2>&1)"

if [[ "$verification" != "[true]" ]]; then
  echo "ERROR: database-level editor authentication check failed" >&2
  exit 1
fi

printf 'Surrealist editor reconciled: user=%s scope=%s/%s role=EDITOR\n' \
  "$EDITOR_USERNAME" "$SURREAL_NAMESPACE" "$SURREAL_DATABASE"
