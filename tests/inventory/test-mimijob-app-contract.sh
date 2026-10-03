#!/usr/bin/env bash
# Cross-repository integration check: requires an explicit MimiJob checkout.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
APP="${1:?usage: test-mimijob-app-contract.sh /absolute/path/to/mimijob}"
fail() { echo "MimiJob app contract failed: $*" >&2; exit 1; }
[[ "$APP" == /* && -d "$APP" ]] || fail "expected an existing absolute checkout path"
# shellcheck disable=SC1091
source "$ROOT/hosts/jonquil/services/mimijob/runtime-versions.conf"
[[ "$(jq -r .packageManager "$APP/package.json")" == "pnpm@$PNPM_VERSION" ]] || fail "application pnpm pin drift"
if grep -Eq 'pocketbase-migrate|pb:migrate|--automigrate=true|superuser upsert' "$APP/process-compose.yaml"; then
  fail "Process Compose embeds an implicit PocketBase mutation"
fi
grep -Fq 'pocketbase-serve.sh' "$APP/process-compose.yaml" || fail "explicit serve wrapper missing"
grep -Fq "'/api/models': assistantUrl" "$APP/vite.config.ts" || fail "assistant proxy missing"
grep -Fq "'/api': pocketbaseUrl" "$APP/vite.config.ts" || fail "PocketBase same-origin fallback missing"
grep -Fq 'MIMIJOB_PUBLIC_HOST' "$APP/vite.config.ts" || fail "public HMR host missing"
printf 'MimiJob cross-repository app contract passed\n'
