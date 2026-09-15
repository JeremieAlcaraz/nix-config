#!/usr/bin/env bash
# shellcheck disable=SC2016 # Single-quoted program is evaluated intentionally on Heather.
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
case "$MODE" in dry-run|apply) ;; *) echo "Usage: install-clover-credential.sh [dry-run|apply] [confirmation]" >&2; exit 2 ;; esac
KEY_FILE="${MIMIHOME_CLOVER_API_KEY_FILE:-}"
REMOTE_HOST="${HEATHER_TAILSCALE_TARGET:-root@heather}"

cat <<EOF
Heather Mimihome Clover credential plan
  mode:        $MODE
  destination: /etc/mimihome/model-api-key (root:root 0600)
  transport:   caller-owned local 0600 file over Tailscale SSH stdin

The secret value is never accepted as a command-line argument or printed.
EOF

if [[ "$MODE" == dry-run ]]; then
  echo "DRY RUN: no credential was read and Heather was not contacted."
  exit 0
fi
[[ "$CONFIRMATION" == heather ]] || { echo "exact confirmation required: apply heather" >&2; exit 2; }
[[ -n "$KEY_FILE" && -f "$KEY_FILE" && ! -L "$KEY_FILE" && -s "$KEY_FILE" ]] || { echo "MIMIHOME_CLOVER_API_KEY_FILE must name a nonempty regular file" >&2; exit 1; }
mode="$(stat -f '%Lp' "$KEY_FILE" 2>/dev/null || stat -c '%a' "$KEY_FILE")"
[[ "$mode" == 600 ]] || { echo "credential source must have mode 0600" >&2; exit 1; }
command -v tailscale >/dev/null 2>&1 || { echo "tailscale CLI is required" >&2; exit 127; }

tailscale ssh "$REMOTE_HOST" 'set -euo pipefail; umask 077; install -d -m 0755 -o root -g root /etc/mimihome; tmp=$(mktemp /etc/mimihome/.model-api-key.XXXXXX); trap '\''rm -f "$tmp"'\'' EXIT; cat >"$tmp"; test -s "$tmp"; chown root:root "$tmp"; chmod 0600 "$tmp"; mv -f "$tmp" /etc/mimihome/model-api-key; trap - EXIT' <"$KEY_FILE"
printf 'Heather Mimihome Clover credential installed without displaying its value.\n'
