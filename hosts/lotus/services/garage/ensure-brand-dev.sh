#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export DEV_STORAGE_APP="brand"
export DEV_STORAGE_BUCKET="brand-dev"
export DEV_STORAGE_KEY_NAME="brand-dev-app"
export DEV_STORAGE_ENDPOINT="https://host.tailnet.example"
exec "$ROOT/ensure-inspiration-dev.sh" "$@"
