#!/usr/bin/env bash
# shellcheck disable=SC2088 # Profile values deliberately preserve a literal ~/ prefix.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
COSMOS="$ROOT/hosts/cosmos/services/oss"
SYNC="$ROOT/hosts/marigold/services/oss-sync"
PROFILE="$SYNC/live-mirror.json"
SHARED="$ROOT/ops/mutagen/live-mirror"
fail() { echo "OSS live contract test failed: $*" >&2; exit 1; }

[[ "$(yq -r '.metadata.environment' "$ROOT/hosts/cosmos/inventory.yaml")" == personal ]] || fail "Cosmos is not personal"
[[ "$(yq -r '.spec.workloads[] | select(.name == "oss") | .runtime' "$ROOT/hosts/cosmos/inventory.yaml")" == process-compose ]] || fail "OSS is not Process Compose"

"$SHARED/profile.py" validate "$PROFILE" --repo-root "$ROOT" >/dev/null
[[ "$(jq -r '.source' "$PROFILE")" == '~/code/oss-observatory' ]] || fail "alpha drift"
[[ "$(jq -r '.destination.host + ":" + .destination.path' "$PROFILE")" == 'root@host.tailnet.example.:/opt/daisy-apps/oss/mirror' ]] || fail "beta drift"
[[ "$(jq -r '.ownership.owner + ":" + .ownership.group' "$PROFILE")" == oss:oss ]] || fail "beta ownership drift"
[[ "$(jq -r '.session.name' "$PROFILE")" == oss-observatory-cosmos ]] || fail "session drift"
[[ "$(jq -r '.session.state_directory' "$PROFILE")" == '~/.local/state/live-mirror/oss-sync' ]] || fail "state isolation drift"
[[ "$(jq -r '.compatibility.strategy' "$PROFILE")" == replace ]] || fail "legacy replacement contract missing"
merged_ignores="$("$SHARED/profile.py" ignores "$PROFILE" --repo-root "$ROOT" --common-ignores "$SHARED/common-ignores.txt")"
for ignore in '.bin' node_modules dist var pb_data secrets '.env.*' '*.sqlite'; do
  grep -Fxq "$ignore" <<<"$merged_ignores" || fail "missing ignore $ignore"
done
find "$SYNC" -maxdepth 1 -type f | grep -Eq '/(apply|bootstrap|check|install-launchd|oss-sync)\.sh$' && fail "profile duplicates shared controller"

grep -Fq 'User=oss' "$COSMOS/oss-live.service" || fail "runtime is not unprivileged"
grep -Fq -- '--no-server' "$COSMOS/oss-live.service" || fail "Process Compose server is enabled"
for listener in \
  'POCKETBASE_HTTP=127.0.0.1:8090' \
  'OSS_OBSERVATORY_OPS_HOST=127.0.0.1' \
  'OSS_OBSERVATORY_POCKETBASE_PROXY_TARGET=http://127.0.0.1:8090' \
  'ASTER_CROCUS_HOST=root@crocus'; do
  grep -Fq "$listener" "$COSMOS/oss-live.conf" || fail "missing loopback contract $listener"
done
grep -Fq 'POCKETBASE_DATA_DIR=/opt/daisy-apps/oss/data/pb_data' "$COSMOS/oss-live.conf" || fail "PocketBase data path drift"
grep -Fq 'npm run live:web' "$COSMOS/process-compose.yml" || fail "Vite process missing"
grep -Fq 'npm run live:pb' "$COSMOS/process-compose.yml" || fail "PocketBase process missing"
grep -Fq 'npm run live:ops' "$COSMOS/process-compose.yml" || fail "Aster bridge process missing"

"$ROOT/hosts/cosmos/scripts/prepare-live.sh" dry-run >/dev/null
"$ROOT/hosts/cosmos/scripts/pre-cutover-snapshot.sh" dry-run | grep -Fq 'no service, package, data, archive or runtime mutation'
"$ROOT/hosts/cosmos/scripts/restic-restore-smoke.sh" dry-run | grep -Fq 'no service, backup, restore, archive or data mutation'
grep -Fq "PRAGMA quick_check" "$ROOT/hosts/cosmos/scripts/pre-cutover-snapshot.sh" || fail "snapshot SQLite validation missing"
grep -Fq "sha256sum -c" "$ROOT/hosts/cosmos/scripts/pre-cutover-snapshot.sh" || fail "snapshot checksum validation missing"
grep -Fq -- '--automigrate=false' "$ROOT/hosts/cosmos/scripts/pre-cutover-snapshot.sh" || fail "isolated PocketBase validation must disable migrations"
"$ROOT/hosts/cosmos/scripts/apply.sh" dry-run >/dev/null
"$SHARED/apply.sh" "$PROFILE" dry-run >/dev/null
"$SHARED/launchd.sh" "$PROFILE" dry-run >/dev/null
for recipe in validate apply start status monitor flush pause resume smoke check stop launchd-check test; do
  rg -q "^oss-sync-${recipe}" "$ROOT/justfile" || fail "missing shared recipe: $recipe"
done

printf 'OSS personal-live tests: inventory, shared mirror, runtime, Aster and dry-run contracts passed\n'
