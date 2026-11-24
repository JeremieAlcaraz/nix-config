#!/usr/bin/env bash
# Private archive of Jérémie's ChatGPT export attachments and original ZIPs.
# The SQLite text index stays on marigold; heavy files live here.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export DEV_STORAGE_APP="chatgpt-archive"
export DEV_STORAGE_BUCKET="chatgpt-archive"
export DEV_STORAGE_KEY_NAME="chatgpt-archive-app"
export DEV_STORAGE_ENDPOINT="https://host.tailnet.example"
exec "$ROOT/ensure-inspiration-dev.sh" "$@"
