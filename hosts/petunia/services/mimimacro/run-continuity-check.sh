#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
CONFIRM="MIMIMACRO-CONTINUITY-PETUNIA"
TARGET="${PETUNIA_TAILSCALE_TARGET:-root@petunia}"
case "$MODE" in
  dry-run)
    cat <<EOF
MimiMacro continuity verification plan
  target:       $TARGET loopback API
  reads:        restored recipes, destination credential and run history
  replay:       known accepted SeLoger capture; MimiHome must return replayed=true
  writes:       one additional durable Petunia run record; no new MimiHome import
  confirmation: $CONFIRM
EOF
    ;;
  apply)
    [[ "$CONFIRMATION" == "$CONFIRM" ]] || { echo "exact confirmation required: $CONFIRM" >&2; exit 2; }
    tailscale ssh "$TARGET" '/opt/mimimacro/ops/check-continuity.sh'
    ;;
  *) echo "usage: $0 [dry-run|apply] [confirmation]" >&2; exit 2 ;;
esac
