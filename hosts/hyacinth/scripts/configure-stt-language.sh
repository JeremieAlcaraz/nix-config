#!/usr/bin/env bash
# Correction #847 : langue explicite, pas de sync de config/auth ni restart.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE="${1:-dry-run}"
case "$MODE" in
  dry-run|apply) ;;
  *) echo 'Usage: configure-stt-language.sh [dry-run|apply]' >&2; exit 2 ;;
esac
ARGS=''
[[ "$MODE" != apply ]] || ARGS=' --apply'
ssh -o BatchMode=yes -o ConnectTimeout=10 crocus \
  "pct exec 113 -- /root/c/hermes-agent/venv/bin/python - --config /root/.local/state/hermes-runtime/config.yaml$ARGS" \
  < "$HERE/configure-stt-language.py"
