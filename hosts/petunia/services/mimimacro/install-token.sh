#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
CONFIRM="MIMIMACRO-TOKEN-PETUNIA"
SOURCE="${MIMIMACRO_SOURCE:-$HOME/Downloads/mimimacro-poc}"
TOKEN_FILE="${MIMIMACRO_TOKEN_SOURCE:-$SOURCE/.data/token}"
REMOTE_HOST="${PETUNIA_TAILSCALE_TARGET:-root@petunia}"

case "$MODE" in
  dry-run)
    cat <<EOF
MimiMacro Hub API token installation plan
  source:       ignored local .data/token (value never displayed)
  host:         $REMOTE_HOST
  destination:  /etc/mimimacro/api-token (root:root 0600)
  effect:       preserve the existing extension pairing on the dedicated host
  confirmation: $CONFIRM
EOF
    exit 0
    ;;
  apply)
    [[ "$CONFIRMATION" == "$CONFIRM" ]] || { echo "exact confirmation required: $CONFIRM" >&2; exit 2; }
    ;;
  *) echo "usage: $0 [dry-run|apply] [confirmation]" >&2; exit 2 ;;
esac

[[ -f "$TOKEN_FILE" ]] || { echo "missing token source: $TOKEN_FILE" >&2; exit 1; }
token=$(tr -d '[:space:]' <"$TOKEN_FILE")
[[ "$token" =~ ^[0-9a-f]{64}$ ]] || { echo 'unexpected MimiMacro token format' >&2; exit 1; }
# shellcheck disable=SC2016 # Variables expand on the remote host.
printf '%s\n' "$token" | tailscale ssh "$REMOTE_HOST" \
  'set -euo pipefail; install -d -m 0755 -o root -g root /etc/mimimacro; tmp=$(mktemp /etc/mimimacro/.api-token.XXXXXX); trap '\''rm -f "$tmp"'\'' EXIT; cat >"$tmp"; test "$(tr -d "[:space:]" <"$tmp" | wc -c)" -eq 64; install -m 0600 -o root -g root "$tmp" /etc/mimimacro/api-token'
printf '%s\n' 'MimiMacro Hub API token installed without displaying its value.'
