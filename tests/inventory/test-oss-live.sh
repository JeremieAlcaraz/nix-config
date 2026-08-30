#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
COSMOS="$ROOT/hosts/cosmos/services/oss"
SYNC="$ROOT/hosts/marigold/services/oss-sync"
fail() { echo "OSS live contract test failed: $*" >&2; exit 1; }

[[ "$(yq -r '.metadata.environment' "$ROOT/hosts/cosmos/inventory.yaml")" == personal ]] || fail "Cosmos is not personal"
[[ "$(yq -r '.spec.workloads[] | select(.name == "oss") | .runtime' "$ROOT/hosts/cosmos/inventory.yaml")" == process-compose ]] || fail "OSS is not Process Compose"

grep -Fq 'mode one-way-replica' "$SYNC/oss-sync.sh" || fail "Mutagen is not one-way-replica"
grep -Fq -- '--ignore-vcs' "$SYNC/oss-sync.sh" || fail "VCS ignore is absent"
for ignore in '.bin' node_modules dist var pb_data secrets '.env.*'; do
  grep -Fq "\"$ignore\"" "$SYNC/oss-sync.sh" || fail "missing ignore $ignore"
done
if grep -Eq '^[[:space:]]*(reset|terminate)\)' "$SYNC/oss-sync.sh"; then
  fail "destructive session command is exposed"
fi
grep -Fq 'StrictHostKeyChecking=yes' "$SYNC/openssh/ssh" || fail "strict SSH is absent"
grep -Fq 'MUTAGEN_VERSION=0.18.1' "$SYNC/runtime-versions.env" || fail "Mutagen version is not pinned"

grep -Fq 'User=oss' "$COSMOS/oss-live.service" || fail "runtime is not unprivileged"
grep -Fq -- '--no-server' "$COSMOS/oss-live.service" || fail "Process Compose server is enabled"
for listener in \
  'POCKETBASE_HTTP=127.0.0.1:8090' \
  'OSS_OBSERVATORY_OPS_HOST=127.0.0.1' \
  'OSS_OBSERVATORY_POCKETBASE_PROXY_TARGET=http://127.0.0.1:8090'; do
  grep -Fq "$listener" "$COSMOS/oss-live.conf" || fail "missing loopback contract $listener"
done
grep -Fq 'POCKETBASE_DATA_DIR=/opt/daisy-apps/oss/data/pb_data' "$COSMOS/oss-live.conf" || fail "PocketBase data path drift"
grep -Fq 'npm run live:web' "$COSMOS/process-compose.yml" || fail "Vite process missing"
grep -Fq 'npm run live:pb' "$COSMOS/process-compose.yml" || fail "PocketBase process missing"
grep -Fq 'npm run live:ops' "$COSMOS/process-compose.yml" || fail "Aster bridge process missing"

"$ROOT/hosts/cosmos/scripts/prepare-live.sh" dry-run >/dev/null
"$ROOT/hosts/cosmos/scripts/apply.sh" dry-run >/dev/null
"$SYNC/apply.sh" dry-run >/dev/null

printf 'OSS personal-live tests: inventory, mirror, runtime, Aster and dry-run contracts passed\n'
