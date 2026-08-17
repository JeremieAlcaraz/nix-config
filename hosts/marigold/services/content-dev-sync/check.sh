#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
"$ROOT/install-launchd.sh" check
exec "$ROOT/content-dev-sync.sh" check
