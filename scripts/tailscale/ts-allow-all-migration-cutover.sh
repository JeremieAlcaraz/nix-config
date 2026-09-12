#!/usr/bin/env bash
set -euo pipefail

if [[ "$#" -ne 2 ]]; then
  echo 'Usage: ts-allow-all-migration-cutover.sh <reviewed-plan.json> APPLY-TAILNET-ACL-MIGRATION' >&2
  exit 2
fi

PLAN="$1"
CONFIRMATION="$2"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"
MIGRATION_TOOL="${TS_MIGRATION_TOOL:-$ROOT/scripts/tailscale/ts-allow-all-migration.py}"
SMOKE_TOOL="${TS_MIGRATION_SMOKE_TOOL:-$ROOT/scripts/tailscale/ts-allow-all-migration-smoke.sh}"

if [[ "$CONFIRMATION" != 'APPLY-TAILNET-ACL-MIGRATION' ]]; then
  echo 'ERROR: exact APPLY-TAILNET-ACL-MIGRATION confirmation required' >&2
  exit 2
fi

"$MIGRATION_TOOL" apply \
  --plan "$PLAN" \
  --confirm "$CONFIRMATION"

if "$SMOKE_TOOL"; then
  echo 'Tailnet migration applied and post-apply smoke passed.'
  exit 0
fi

echo 'ERROR: post-apply smoke failed; rolling back the exact reviewed pre-migration policy' >&2
"$MIGRATION_TOOL" rollback \
  --plan "$PLAN" \
  --confirm ROLLBACK-TAILNET-ACL-MIGRATION

echo 'Rollback applied and checksum verified.' >&2
exit 1
