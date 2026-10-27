#!/usr/bin/env bash
# Linux/root integration fixture: reproduce historical cache ownership drift.
set -euo pipefail
SERVICE="${MIMIBOOK_SERVICE_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../hosts/buttercup/services/mimibook" && pwd)}"
[[ "$(uname -s)" == Linux && "$(id -u)" == 0 ]] || { echo 'Requires Linux/root and the mimibook account' >&2; exit 1; }
id mimibook >/dev/null
fixture="$(mktemp -d /var/tmp/mimibook-cache-test.XXXXXX)"
trap 'rm -rf "$fixture"' EXIT
chmod 0755 "$fixture"
mkdir -p "$fixture/cache/corepack/v1/pnpm" "$fixture/cache/pnpm-store"
touch "$fixture/cache/corepack/v1/pnpm/package.json" "$fixture/outside"
ln -s "$fixture/outside" "$fixture/cache/corepack/outside-link"
for attempt in 1 2; do
  MIMIBOOK_CACHE_ROOT="$fixture/cache" bash "$SERVICE/converge-cache.sh"
  [[ "$(stat -c '%U:%G' "$fixture/cache/corepack/v1/pnpm/package.json")" == mimibook:mimibook ]]
  [[ "$(stat -c '%U:%G' "$fixture/outside")" == root:root ]]
  runuser -u mimibook -- touch "$fixture/cache/corepack/v1/write-$attempt"
done
ln -s "$fixture/cache" "$fixture/linked-cache"
if MIMIBOOK_CACHE_ROOT="$fixture/linked-cache" bash "$SERVICE/converge-cache.sh"; then
  echo 'symlink cache root was accepted' >&2; exit 1
fi
printf 'Mimibook cache regression: ownership recovery, user writes, idempotence and symlink isolation passed\n'
