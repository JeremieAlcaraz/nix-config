#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export DEV_STORAGE_APP="imagia"
export DEV_STORAGE_BUCKET="imagia-dev"
export DEV_STORAGE_KEY_NAME="imagia-dev-app"
export DEV_STORAGE_ENDPOINT="https://host.tailnet.example"
exec "$ROOT/ensure-inspiration-dev.sh" "$@"
