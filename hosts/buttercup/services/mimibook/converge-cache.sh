#!/usr/bin/env bash
set -euo pipefail

# Only reconstructible package-manager caches are converged here.
CACHE_ROOT="${MIMIBOOK_CACHE_ROOT:-/var/cache/mimibook}"
[[ "$(id -u)" == 0 ]] || { echo "cache convergence must run as root" >&2; exit 1; }
[[ "$CACHE_ROOT" == /* && "$CACHE_ROOT" != / ]] || { echo "invalid cache root" >&2; exit 1; }
for directory in "$CACHE_ROOT" "$CACHE_ROOT/corepack" "$CACHE_ROOT/pnpm-store"; do
  [[ ! -L "$directory" ]] || { echo "refusing symlink cache directory: $directory" >&2; exit 1; }
  install -d -m 0750 -o mimibook -g mimibook "$directory"
done
# Repair historical root-created entries without following symbolic links.
chown -R -P --no-dereference mimibook:mimibook "$CACHE_ROOT/corepack" "$CACHE_ROOT/pnpm-store"
runuser -u mimibook -- test -w "$CACHE_ROOT/corepack"
printf 'Mimibook package-manager cache ownership converged\n'
