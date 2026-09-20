#!/usr/bin/env bash
# shellcheck disable=SC2016 # Literal shell contract strings are asserted below.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SERVICE="$ROOT/hosts/heather/services/mimihome"
fail() { echo "mimihome-live test failed: $*" >&2; exit 1; }

required=(runtime-versions.conf runtime.env.template npmrc.public models.json settings.json mimihome.service install-runtime.sh apply-runtime.sh deploy-live.sh check-runtime.sh smoke.sh smoke-hmr.sh install-clover-credential.sh install-auto-session-credentials.sh migrate-mimimacro-imports.sh)
for file in "${required[@]}"; do [[ -f "$SERVICE/$file" ]] || fail "missing $file"; done
for script in install-runtime.sh apply-runtime.sh deploy-live.sh check-runtime.sh smoke.sh smoke-hmr.sh install-clover-credential.sh install-auto-session-credentials.sh migrate-mimimacro-imports.sh; do
  [[ -x "$SERVICE/$script" ]] || fail "script is not executable: $script"
done

# shellcheck disable=SC1091
source "$SERVICE/runtime-versions.conf"
[[ "$NODE_VERSION" == 22.23.1 && "$PNPM_VERSION" == 10.32.1 && "$POCKETBASE_VERSION" == 0.40.3 && "$PROCESS_COMPOSE_VERSION" == 1.116.0 ]] || fail "runtime version drift"
for checksum in "$NODE_LINUX_X64_SHA256" "$POCKETBASE_LINUX_AMD64_SHA256" "$PROCESS_COMPOSE_LINUX_AMD64_SHA256"; do
  [[ "$checksum" =~ ^[0-9a-f]{64}$ ]] || fail "invalid runtime checksum"
done

grep -Fq 'User=mimihome' "$SERVICE/mimihome.service" || fail "service user drift"
grep -Fq 'WorkingDirectory=/srv/mimihome/repo' "$SERVICE/mimihome.service" || fail "service source drift"
grep -Fq 'LoadCredential=model-api-key:/etc/mimihome/model-api-key' "$SERVICE/mimihome.service" || fail "model systemd credential missing"
grep -Fq 'LoadCredential=bootstrap-email:/etc/mimihome/bootstrap-email' "$SERVICE/mimihome.service" || fail "email systemd credential missing"
grep -Fq 'LoadCredential=bootstrap-password:/etc/mimihome/bootstrap-password' "$SERVICE/mimihome.service" || fail "password systemd credential missing"
grep -Fq 'ReadOnlyPaths=/srv/mimihome/repo /etc/mimihome /opt/infra/mimihome' "$SERVICE/mimihome.service" || fail "read-only runtime boundary missing"
grep -Fq 'RuntimeDirectory=mimihome' "$SERVICE/mimihome.service" || fail "ephemeral auth runtime directory missing"
grep -Fq 'RuntimeDirectoryMode=0700' "$SERVICE/mimihome.service" || fail "ephemeral auth runtime directory mode drift"
grep -Fq 'BindPaths=/var/cache/mimihome/deps-workspace/node_modules:/srv/mimihome/repo/node_modules' "$SERVICE/mimihome.service" || fail "dependency bind mount missing"
grep -Fq 'ReadWritePaths=/var/lib/mimihome /var/cache/mimihome /srv/mimihome/repo/node_modules' "$SERVICE/mimihome.service" || fail "writable runtime boundary drift"
grep -Fq 'process-compose --no-server -f process-compose.yaml' "$SERVICE/mimihome.service" || fail "Process Compose supervision missing"
grep -Fq 'PATH="$INSTALL/node/bin:/usr/bin:/bin"' "$SERVICE/install-runtime.sh" || fail "private Node bootstrap PATH missing"
[[ "$(grep -Fc 'cd "$SOURCE"' "$SERVICE/install-runtime.sh")" -ge 2 ]] || fail "Corepack project contexts missing"
grep -Fq 'cd "$DEPS_WORKSPACE"' "$SERVICE/install-runtime.sh" || fail "pnpm dependency workspace context missing"
! grep -Fq 'pnpm" --dir' "$SERVICE/install-runtime.sh" || fail "pnpm shim must not start from the remote root directory"
grep -Fq 'DEPS_WORKSPACE=/var/cache/mimihome/deps-workspace' "$SERVICE/install-runtime.sh" || fail "external dependency workspace missing"
grep -Fq -- '--prod=false' "$SERVICE/install-runtime.sh" || fail "development dependencies must be installed for HMR"
grep -Fq 'rm -rf "$SOURCE/node_modules"' "$SERVICE/install-runtime.sh" || fail "reconstructible mirror placeholder reset missing"
grep -Fq 'find "$SOURCE/node_modules" -mindepth 1 -delete' "$SERVICE/install-runtime.sh" || fail "pnpm workspace residue cleanup missing"
grep -Fq '! -f "$DEPS_WORKSPACE/node_modules/tsx/dist/cli.mjs"' "$SERVICE/install-runtime.sh" || fail "incomplete dependency cache recovery missing"
grep -Fq 'exec /opt/infra/mimihome/node/bin/node /var/cache/mimihome/deps-workspace/node_modules/tsx/dist/cli.mjs' "$SERVICE/install-runtime.sh" || fail "tsx runtime wrapper missing"

for value in \
  MIMIHOME_RUNTIME_MODE=server \
  MIMIHOME_PB_HTTP=127.0.0.1:8090 \
  MIMIHOME_PB_SERVE_MIGRATIONS_DIR=/var/lib/mimihome/runtime-migrations \
  GRIDFLOW_AUTH_MODE=local \
  GRIDFLOW_BOOTSTRAP_EMAIL_FILE=/run/credentials/mimihome.service/bootstrap-email \
  GRIDFLOW_BOOTSTRAP_PASSWORD_FILE=/run/credentials/mimihome.service/bootstrap-password \
  GRIDFLOW_ASSISTANT_PORT=8091 \
  GRIDFLOW_PI_AUTH_PATH=/run/mimihome/auth.json \
  MIMIHOME_WEB_HOST=127.0.0.1 \
  MIMIHOME_WEB_PORT=5173 \
  MIMIMACRO_ALLOWED_CALLBACKS=https://host.tailnet.example/v1/destinations/mimihome/callback \
  MIMIHOME_HMR_PROTOCOL=wss \
  MIMIHOME_HMR_CLIENT_PORT=443; do
  grep -Fxq "$value" "$SERVICE/runtime.env.template" || fail "runtime env missing: $value"
done
! grep -Eq 'MIMIHOME_MIGRATION_APPROVED|GRIDFLOW_BOOTSTRAP_(EMAIL|PASSWORD)=|API_KEY=|/pb_migrations$' "$SERVICE/runtime.env.template" || fail "runtime env embeds migration approval, executable migrations or a secret"
grep -Fq '!cat /run/credentials/mimihome.service/model-api-key' "$SERVICE/models.json" || fail "model credential command drift"
! rg -n 'sk-[A-Za-z0-9]|Bearer [A-Za-z0-9]|CLOVER_API_KEY=' "$SERVICE" >/dev/null || fail "possible embedded credential"

for port in 5173 8090 8091; do grep -Fq "$port" "$SERVICE/check-runtime.sh" || fail "listener check missing for $port"; done
grep -Fq 'runtime check failed at line' "$SERVICE/check-runtime.sh" || fail "runtime check diagnostics missing"
grep -Fq 'http://127.0.0.1:5173/api/dev-session' "$SERVICE/check-runtime.sh" || fail "transparent session health check missing"
grep -Fq 'http://127.0.0.1:8091/api/models' "$SERVICE/check-runtime.sh" || fail "ephemeral model auth initialization check missing"
grep -Fq 'for credential in model-api-key bootstrap-email bootstrap-password' "$SERVICE/check-runtime.sh" || fail "runtime credential permission checks missing"
grep -Fq 'runtime install failed at line' "$SERVICE/install-runtime.sh" || fail "runtime install diagnostics missing"
grep -Fq 'value != {}' "$SERVICE/apply-runtime.sh" || fail "persistent auth quarantine must reject non-empty credentials"
grep -Fq 'generated-empty-auth.json' "$SERVICE/apply-runtime.sh" || fail "verified-empty persistent auth quarantine missing"
grep -Fq 'GRIDFLOW_PI_AUTH_PATH=/run/mimihome/auth.json' "$SERVICE/check-runtime.sh" || fail "ephemeral auth runtime check missing"
grep -Fq 'pocketbase_child_recovery=passed' "$SERVICE/smoke.sh" || fail "PocketBase recovery smoke missing"
grep -Fq 'without restarting Vite or its supervisor' "$SERVICE/smoke-hmr.sh" || fail "HMR convergence smoke missing"
grep -Fq 'MIMIHOME_PB_SERVE_MIGRATIONS_DIR=/var/lib/mimihome/runtime-migrations' "$SERVICE/runtime.env.template" || fail "serve-only empty migrations boundary missing"
grep -Fq 'assistant_child_recovery=passed' "$SERVICE/smoke.sh" || fail "assistant recovery smoke missing"
grep -Fq 'vite_child_recovery=passed' "$SERVICE/smoke.sh" || fail "Vite recovery smoke missing"
! rg -n 'pocketbase-migrate|pb:migrate|MIMIHOME_MIGRATION_APPROVED=1|tailscale[[:space:]]+serve|ntn[[:space:]]+api' \
  "$SERVICE/install-runtime.sh" "$SERVICE/apply-runtime.sh" "$SERVICE/deploy-live.sh" "$SERVICE/smoke.sh" "$SERVICE/install-clover-credential.sh" >/dev/null || fail "runtime scripts cross migration/publication boundary"

fake="$(mktemp -d)"
trap 'rm -rf "$fake"' EXIT
mkdir -p "$fake/bin"
printf '#!/bin/sh\necho unexpected tailscale call >&2\nexit 99\n' >"$fake/bin/tailscale"
chmod +x "$fake/bin/tailscale"
PATH="$fake/bin:$PATH" "$SERVICE/deploy-live.sh" dry-run >/dev/null
PATH="$fake/bin:$PATH" "$SERVICE/install-clover-credential.sh" dry-run >/dev/null
PATH="$fake/bin:$PATH" "$SERVICE/install-auto-session-credentials.sh" dry-run >/dev/null
[[ ! -e "$fake/remote-called" ]] || fail "dry-run contacted a remote"

PATH="$fake/bin:$PATH" "$SERVICE/migrate-mimimacro-imports.sh" dry-run >/dev/null
[[ ! -e "$fake/remote-called" ]] || fail "migration dry-run contacted a remote"
grep -Fq 'MIMIHOME-MIMIMACRO-MIGRATIONS-HEATHER' "$SERVICE/migrate-mimimacro-imports.sh" || fail "MimiMacro migration confirmation drift"
grep -Fq 'mimimacro-imports-' "$SERVICE/migrate-mimimacro-imports.sh" || fail "MimiMacro migration snapshot missing"

for recipe in clover-credential auto-session-credentials runtime-apply runtime-check mimimacro-migrate runtime-smoke hmr-smoke runtime-test; do
  rg -q "^mimihome-${recipe}" "$ROOT/justfile" || fail "missing just recipe: mimihome-$recipe"
done
[[ "$(yq -r '.spec.workloads[] | select(.name=="mimihome") | .ports.web' "$ROOT/hosts/heather/inventory.yaml")" == 5173 ]] || fail "web port inventory drift"
[[ "$(yq -r '.spec.workloads[] | select(.name=="mimihome") | .ports.pocketbase' "$ROOT/hosts/heather/inventory.yaml")" == 8090 ]] || fail "PocketBase port inventory drift"
[[ "$(yq -r '.spec.workloads[] | select(.name=="mimihome") | .ports.assistant' "$ROOT/hosts/heather/inventory.yaml")" == 8091 ]] || fail "assistant port inventory drift"
[[ "$(yq -r '.spec.secrets.provider' "$ROOT/hosts/heather/inventory.yaml")" == runtime-env ]] || fail "Heather secret provider must match the Clover runtime source"
grep -Fq 'CLOVER_CTID="${CLOVER_CTID:-115}"' "$SERVICE/install-clover-credential.sh" || fail "Clover credential source drift"
grep -Fq 'MIMIHOME-CLOVER-HEATHER' "$SERVICE/install-clover-credential.sh" || fail "credential confirmation drift"
grep -Fq 'MIMIHOME-AUTOSESSION-HEATHER' "$SERVICE/install-auto-session-credentials.sh" || fail "auto-session confirmation drift"
grep -Fq 'auth-with-password' "$SERVICE/install-auto-session-credentials.sh" || fail "owner credential proof missing"

printf 'mimihome-live tests: pinned runtime, systemd hardening, loopback boundaries, credentials, recovery, dry-runs and scope passed\n'
