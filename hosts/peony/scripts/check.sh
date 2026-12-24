#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
"$ROOT/hosts/daisy/scripts/app-check.sh" "brand" "peony"
"$ROOT/hosts/daisy/scripts/app-check.sh" "signakit" "peony"
