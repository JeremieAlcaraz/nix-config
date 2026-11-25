#!/usr/bin/env bash
# One owner for the source key consumed by MimiFit Telegram and Web.
# Restore both native profiles first; this entry point only reconciles the key.
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)
phase=${1:-plan}
if (($#)); then shift; fi
exec python3 "$root/ops/remote-workspace/clover.py" "$phase" anemone-telegram "$@"
