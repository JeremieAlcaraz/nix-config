#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
MODULE="$ROOT/hosts/mimosa/services/j12zdotcom/surrealist-editor.nix"
WEBSERVER="$ROOT/hosts/mimosa/services/j12zdotcom/webserver.nix"
HELPER="$ROOT/hosts/mimosa/services/j12zdotcom/scripts/surrealist-editor-reconcile.sh"
HELPER_TEST="$ROOT/hosts/mimosa/services/j12zdotcom/scripts/surrealist-editor-reconcile.test.sh"
SECRET_EXAMPLE="$ROOT/hosts/mimosa/secrets/mimosa.yaml.example"

for file in "$MODULE" "$WEBSERVER" "$HELPER" "$HELPER_TEST" "$SECRET_EXAMPLE"; do
  test -f "$file"
done

bash -n "$HELPER" "$HELPER_TEST"
"$HELPER_TEST"

grep -Fq './surrealist-editor.nix' "$WEBSERVER"
grep -Fq 'services.j12zdotcom-surrealist-editor = {' "$WEBSERVER"
grep -Fq 'surrealdbPackage = surrealdb_3_0_5;' "$WEBSERVER"

grep -Fq 'j12zdotcom_surrealist_editor/password' "$MODULE"
grep -Fq 'EnvironmentFile = [ runtimeEnvFile secretEnvFile ];' "$MODULE"
grep -Fq 'LoadCredential =' "$MODULE"
grep -Fq 'EDITOR_PASSWORD_FILE="$CREDENTIALS_DIRECTORY/editor-password"' "$MODULE"
grep -Fq 'after = [ "j12zdotcom-surrealdb.service" ];' "$MODULE"
grep -Fq 'requires = [ "j12zdotcom-surrealdb.service" ];' "$MODULE"
grep -Fq 'NoNewPrivileges = true;' "$MODULE"
grep -Fq 'ProtectSystem = "strict";' "$MODULE"

grep -Fq 'DEFINE USER OVERWRITE ${EDITOR_USERNAME} ON DATABASE' "$HELPER"
grep -Fq 'ROLES EDITOR' "$HELPER"
grep -Fq 'SURREAL_AUTH_LEVEL=database' "$HELPER"
if grep -Eq 'ON (ROOT|NAMESPACE)|ROLES OWNER' "$HELPER"; then
  echo 'editor reconciler contains elevated identity scope or role' >&2
  exit 1
fi
if grep -Eq '(PASSWORD|PASSHASH)[[:space:]]+[A-Za-z0-9_-]{16,}' "$HELPER"; then
  echo 'editor reconciler appears to embed a credential' >&2
  exit 1
fi

grep -Fq 'j12zdotcom_surrealist_editor:' "$SECRET_EXAMPLE"
grep -Fq 'password: replace-with-url-safe-random-secret' "$SECRET_EXAMPLE"

printf 'Mimosa Surrealist editor contract tests passed\n'
