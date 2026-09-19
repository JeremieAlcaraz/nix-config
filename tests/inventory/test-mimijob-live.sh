#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SERVICE="$ROOT/hosts/jonquil/services/mimijob"
APP="~/Downloads/mimijob"
fail() { echo "mimijob live test failed: $*" >&2; exit 1; }

for file in runtime-versions.conf runtime.env.template npmrc.public models.json settings.json \
  mimijob.service install-clover-credential.sh install-auto-session-credentials.sh install-runtime.sh apply-runtime.sh deploy-live.sh check-runtime.sh smoke.sh; do
  [[ -f "$SERVICE/$file" ]] || fail "missing runtime declaration: $file"
done
for script in install-clover-credential.sh install-auto-session-credentials.sh install-runtime.sh apply-runtime.sh deploy-live.sh check-runtime.sh smoke.sh; do
  [[ -x "$SERVICE/$script" ]] || fail "$script is not executable"
done

# Pinned runtime and application package-manager contract.
# shellcheck disable=SC1091
source "$SERVICE/runtime-versions.conf"
[[ "$NODE_VERSION" == 22.23.1 && "$PNPM_VERSION" == 10.32.1 ]] || fail "Node or pnpm pin drift"
[[ "$PROCESS_COMPOSE_VERSION" == 1.116.0 && "$POCKETBASE_VERSION" == 0.40.3 ]] || fail "runtime pin drift"
for digest in "$NODE_LINUX_X64_SHA256" "$PROCESS_COMPOSE_LINUX_AMD64_SHA256" "$POCKETBASE_LINUX_AMD64_SHA256"; do
  [[ "$digest" =~ ^[0-9a-f]{64}$ ]] || fail "invalid runtime checksum"
done
[[ "$(jq -r .packageManager "$APP/package.json")" == "pnpm@$PNPM_VERSION" ]] || fail "application pnpm pin drift"

# Runtime remains loopback-only and migration authorization is absent.
for expected in \
  MIMIJOB_RUNTIME_MODE=server \
  MIMIJOB_PB_DATA_DIR=/var/lib/mimijob/pocketbase \
  MIMIJOB_PB_SERVE_MIGRATIONS_DIR=/var/lib/mimijob/runtime-migrations \
  MIMIJOB_PB_HTTP=127.0.0.1:8092 \
  GRIDFLOW_AUTH_MODE=local \
  GRIDFLOW_BOOTSTRAP_EMAIL_FILE=/run/credentials/mimijob.service/bootstrap-email \
  GRIDFLOW_BOOTSTRAP_PASSWORD_FILE=/run/credentials/mimijob.service/bootstrap-password \
  GRIDFLOW_ASSISTANT_PORT=8093 \
  GRIDFLOW_PI_AGENT_DIR=/var/lib/mimijob/agent \
  GRIDFLOW_PI_AUTH_PATH=/run/mimijob/auth.json \
  MIMIJOB_WEB_HOST=127.0.0.1 \
  MIMIJOB_WEB_PORT=5174 \
  MIMIJOB_HMR_PROTOCOL=wss \
  MIMIJOB_HMR_CLIENT_PORT=443 \
  OPEN_BROWSER=0; do
  grep -Fxq "$expected" "$SERVICE/runtime.env.template" || fail "runtime env missing: $expected"
done
if grep -Eq '^MIMIJOB_(MIGRATION_APPROVED|PB_MIGRATIONS_DIR)=' "$SERVICE/runtime.env.template"; then
  fail "long-running runtime carries migration authorization"
fi
if grep -Eq 'pocketbase-migrate|pb:migrate|--automigrate=true|superuser upsert' "$APP/process-compose.yaml"; then
  fail "Process Compose embeds an implicit PocketBase mutation"
fi
grep -Fq 'pocketbase-serve.sh' "$APP/process-compose.yaml" || fail "explicit serve wrapper missing"

# systemd owns one hardened supervisor and receives the model key only as a credential.
grep -Fqx 'LoadCredential=model-api-key:/etc/mimijob/model-api-key' "$SERVICE/mimijob.service" || fail "model credential binding missing"
grep -Fqx 'LoadCredential=bootstrap-email:/etc/mimijob/bootstrap-email' "$SERVICE/mimijob.service" || fail "email credential binding missing"
grep -Fqx 'LoadCredential=bootstrap-password:/etc/mimijob/bootstrap-password' "$SERVICE/mimijob.service" || fail "password credential binding missing"
grep -Fq 'process-compose --no-server' "$SERVICE/mimijob.service" || fail "Process Compose server must stay disabled"
grep -Fq 'refusing to delete non-empty persistent Pi auth state' "$SERVICE/install-runtime.sh" || fail "persistent auth remediation must fail closed"
grep -Fq 'BindPaths=/var/cache/mimijob/deps-workspace/node_modules:/srv/mimijob/repo/node_modules' "$SERVICE/mimijob.service" || fail "dependency bind missing"
grep -Fq 'ReadOnlyPaths=/srv/mimijob/repo' "$SERVICE/mimijob.service" || fail "mirror is not read-only in service sandbox"
grep -Fq '!cat /run/credentials/mimijob.service/model-api-key' "$SERVICE/models.json" || fail "model credential command drift"
[[ "$(jq -r .defaultModel "$SERVICE/settings.json")" == gpt-5.6-luna ]] || fail "default model drift"
if rg -n 'cpa_[A-Za-z0-9_-]+' "$SERVICE" --glob '!install-clover-credential.sh' >/dev/null; then fail "credential-like value committed"; fi

# Application routes assistant endpoints first and then PocketBase through the same origin.
grep -Fq "'/api/models': assistantUrl" "$APP/vite.config.ts" || fail "assistant proxy missing"
grep -Fq "'/api': pocketbaseUrl" "$APP/vite.config.ts" || fail "PocketBase same-origin fallback missing"
grep -Fq 'MIMIJOB_PUBLIC_HOST' "$APP/vite.config.ts" || fail "public HMR host missing"

# Inventory and secret ownership are explicit without storing a value.
[[ "$(yq -r '.spec.secrets.required' "$ROOT/hosts/jonquil/inventory.yaml")" == true ]] || fail "runtime secret not declared"
[[ "$(yq -r '.spec.secrets.provider' "$ROOT/hosts/jonquil/inventory.yaml")" == runtime-env ]] || fail "secret provider drift"
! rg -n 'cpa_[A-Za-z0-9_-]+' "$ROOT/hosts/jonquil/secrets" >/dev/null || fail "secret example contains a key"

grep -Fq 'http://127.0.0.1:5174/api/dev-session' "$SERVICE/check-runtime.sh" || fail "transparent session health check missing"
grep -Fq 'for credential in model-api-key bootstrap-email bootstrap-password' "$SERVICE/check-runtime.sh" || fail "runtime credential checks missing"
! grep -Eq 'GRIDFLOW_BOOTSTRAP_(EMAIL|PASSWORD)=' "$SERVICE/runtime.env.template" || fail "runtime env embeds owner credentials"

"$SERVICE/install-clover-credential.sh" dry-run >/dev/null
"$SERVICE/install-auto-session-credentials.sh" dry-run >/dev/null
"$SERVICE/deploy-live.sh" dry-run >/dev/null
"$ROOT/hosts/jonquil/scripts/apply.sh" dry-run >/dev/null
for recipe in mimijob-clover-credential mimijob-auto-session-credentials mimijob-runtime-apply mimijob-runtime-check mimijob-runtime-smoke mimijob-runtime-test; do
  rg -q "^${recipe}" "$ROOT/justfile" || fail "missing just recipe: $recipe"
done

shellcheck "$SERVICE"/*.sh
printf 'mimijob live tests: pins, checksums, loopback, credentials, same-origin proxy, migration guards, dry-runs and recipes passed\n'
