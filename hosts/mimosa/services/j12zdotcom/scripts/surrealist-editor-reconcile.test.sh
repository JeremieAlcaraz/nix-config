#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RECONCILE="$ROOT/surrealist-editor-reconcile.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat >"$TMP/fake-surreal" <<'FAKE'
#!/usr/bin/env bash
set -euo pipefail
query="$(cat)"
state="${FAKE_SURREAL_STATE:?}"
printf '%s' "$query" >"$state.last-query"

if [[ "${SURREAL_AUTH_LEVEL:-}" == root && "$query" == DEFINE\ USER\ OVERWRITE* ]]; then
  password="$(printf '%s' "$query" | sed -n "s/.* PASSWORD '\([^']*\)'.*/\1/p")"
  [[ -n "$password" ]]
  printf '%s' "$password" >"$state.password"
  printf '[null]\n'
  exit 0
fi

if [[ "${SURREAL_AUTH_LEVEL:-}" == database && "${SURREAL_USER:-}" == surrealist_editor ]]; then
  expected="$(cat "$state.password" 2>/dev/null || true)"
  if [[ -n "$expected" && "${SURREAL_PASS:-}" == "$expected" && "$query" == 'RETURN true;' ]]; then
    printf '[true]\n'
    exit 0
  fi
fi

printf '[false]\n'
FAKE
chmod +x "$TMP/fake-surreal"

cat >"$TMP/fake-timeout" <<'FAKE'
#!/usr/bin/env bash
set -euo pipefail
shift
exec "$@"
FAKE
chmod +x "$TMP/fake-timeout"

export SURREAL_BIN="$TMP/fake-surreal"
export TIMEOUT_BIN="$TMP/fake-timeout"
export SURREAL_ENDPOINT="http://127.0.0.1:8000"
export SURREAL_NAMESPACE="prod"
export SURREAL_DATABASE="j12z"
export DATABASE_USER="root"
export DATABASE_PASSWORD="root-secret-not-logged"
export EDITOR_USERNAME="surrealist_editor"
export EDITOR_PASSWORD_FILE="$TMP/editor-password"
export FAKE_SURREAL_STATE="$TMP/editor"

password_one='EditorPassword_One_1234567890abcdef'
printf '%s' "$password_one" >"$EDITOR_PASSWORD_FILE"
chmod 0600 "$EDITOR_PASSWORD_FILE"
output_one="$("$RECONCILE")"
[[ "$output_one" == 'Surrealist editor reconciled: user=surrealist_editor scope=prod/j12z role=EDITOR' ]]
[[ "$output_one" != *"$password_one"* ]]

# The final query is the authentication verification; inspect the saved root query
# by reconciling once more with a wrapper that retains DEFINE statements.
cat >"$TMP/fake-surreal-capture" <<FAKE
#!/usr/bin/env bash
query="\$(cat)"
if [[ "\${SURREAL_AUTH_LEVEL:-}" == root ]]; then printf '%s' "\$query" >"$TMP/define-query"; fi
printf '%s' "\$query" | "$TMP/fake-surreal" "\$@"
FAKE
chmod +x "$TMP/fake-surreal-capture"
SURREAL_BIN="$TMP/fake-surreal-capture" "$RECONCILE" >/dev/null
define_query="$(cat "$TMP/define-query")"
[[ "$define_query" == *'ON DATABASE'* ]]
[[ "$define_query" == *'ROLES EDITOR'* ]]
[[ "$define_query" == *'FOR TOKEN 1h, FOR SESSION 12h'* ]]
[[ "$define_query" != *'ON ROOT'* ]]
[[ "$define_query" != *'ON NAMESPACE'* ]]

# A second reconciliation with the same password is idempotent.
"$RECONCILE" >/dev/null

password_two='EditorPassword_Two_abcdefghijklmnopqrstuvwxyz'
printf '%s' "$password_two" >"$EDITOR_PASSWORD_FILE"
"$RECONCILE" >/dev/null
[[ "$(cat "$FAKE_SURREAL_STATE.password")" == "$password_two" ]]

old_result="$(printf 'RETURN true;\n' | SURREAL_AUTH_LEVEL=database SURREAL_USER=surrealist_editor SURREAL_PASS="$password_one" "$TMP/fake-surreal")"
new_result="$(printf 'RETURN true;\n' | SURREAL_AUTH_LEVEL=database SURREAL_USER=surrealist_editor SURREAL_PASS="$password_two" "$TMP/fake-surreal")"
[[ "$old_result" == '[false]' ]]
[[ "$new_result" == '[true]' ]]

printf 'too-short' >"$EDITOR_PASSWORD_FILE"
if "$RECONCILE" >/dev/null 2>&1; then
  echo 'invalid editor password was accepted' >&2
  exit 1
fi

printf 'Surrealist editor reconciliation tests passed\n'
