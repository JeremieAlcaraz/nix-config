#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2029 # Remote programs are evaluated intentionally on Crocus and Heather.
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
CLOVER_CTID="${CLOVER_CTID:-115}"
PROXMOX_NODE="${PROXMOX_NODE:-crocus}"
CLOVER_URL="${CLOVER_URL:-https://host.tailnet.example/v1}"
REMOTE_HOST="${HEATHER_TAILSCALE_TARGET:-root@heather}"
CONFIRM=MIMIHOME-CLOVER-HEATHER

fail() { printf '[mimihome-clover] ERROR: %s\n' "$*" >&2; exit 1; }
case "$MODE" in
  dry-run)
    cat <<EOF
Heather Mimihome Clover credential plan
  source:      Clover CT $CLOVER_CTID on $PROXMOX_NODE
  endpoint:    $CLOVER_URL
  destination: $REMOTE_HOST:/etc/mimihome/model-api-key (root:root 0600)
  default:     clover/gpt-5.6-luna

No secret is read or transferred in dry-run. Apply never prints the credential.
EOF
    exit 0 ;;
  apply) [[ "$CONFIRMATION" == "$CONFIRM" ]] || fail "confirmation must be $CONFIRM" ;;
  *) fail "Usage: $0 [dry-run|apply] [confirmation]" ;;
esac

command -v ssh >/dev/null 2>&1 || fail "ssh is required"
command -v tailscale >/dev/null 2>&1 || fail "tailscale CLI is required"
command -v curl >/dev/null 2>&1 || fail "curl is required"
command -v jq >/dev/null 2>&1 || fail "jq is required"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
chmod 700 "$tmp"
key_file="$tmp/model-api-key"

ssh "$PROXMOX_NODE" "pct exec '$CLOVER_CTID' -- python3 -c 'import re; from pathlib import Path; m=re.search(r\"cpa_[A-Za-z0-9_-]+\", Path(\"/etc/cliproxyapi/config.yaml\").read_text()); assert m; print(m.group(0))'" | tr -d '\r\n' >"$key_file"
chmod 600 "$key_file"
[[ "$(cat "$key_file")" == cpa_* ]] || fail "Clover credential has an unexpected shape"

models_file="$tmp/models.json"
printf 'header = "Authorization: Bearer %s"\n' "$(cat "$key_file")" | curl -fsS --config - --max-time 30 "$CLOVER_URL/models" >"$models_file"
jq -e '.data | map(.id) | index("gpt-5.6-luna") != null' "$models_file" >/dev/null || fail "Clover does not advertise gpt-5.6-luna"

tailscale ssh "$REMOTE_HOST" 'set -euo pipefail; umask 077; install -d -m 0755 -o root -g root /etc/mimihome; tmp=$(mktemp /etc/mimihome/.model-api-key.XXXXXX); trap '\''rm -f "$tmp"'\'' EXIT; cat >"$tmp"; test -s "$tmp"; chown root:root "$tmp"; chmod 0600 "$tmp"; mv -f "$tmp" /etc/mimihome/model-api-key; trap - EXIT' <"$key_file"
printf 'Heather Mimihome Clover credential installed and Luna availability verified without displaying the key.\n'
