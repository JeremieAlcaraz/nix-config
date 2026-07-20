#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
TUNNEL_ID="${ASSETS_TUNNEL_ID:-aa22a1a7-dc06-4177-a079-ada855e25c6b}"
TUNNEL_NAME="${ASSETS_TUNNEL_NAME:-j12z-assets}"
PUBLIC_HOST="${ASSETS_PUBLIC_HOST:-assets.jeremiealcaraz.com}"
ORIGIN_CERT="${TUNNEL_ORIGIN_CERT:-${HOME}/.cloudflared/cert.pem}"

case "$MODE" in
  dry-run|apply) ;;
  *)
    echo "usage: $0 [dry-run|apply]" >&2
    exit 2
    ;;
esac

for command in cloudflared jq; do
  command -v "$command" >/dev/null || {
    echo "missing required command: $command" >&2
    exit 1
  }
done

if [[ ! -f "$ORIGIN_CERT" ]]; then
  echo "Cloudflare origin certificate not found: $ORIGIN_CERT" >&2
  exit 1
fi

tunnels_json="$(cloudflared tunnel --origincert "$ORIGIN_CERT" list --output json 2>/dev/null)"
actual_name="$(jq -r --arg id "$TUNNEL_ID" '.[] | select(.id == $id) | .name' <<<"$tunnels_json")"
if [[ "$actual_name" != "$TUNNEL_NAME" ]]; then
  echo "expected tunnel ${TUNNEL_NAME} (${TUNNEL_ID}) was not found" >&2
  exit 1
fi

echo "[OK] Cloudflare tunnel exists: ${TUNNEL_NAME} (${TUNNEL_ID})"
echo "[PLAN] route ${PUBLIC_HOST} to ${TUNNEL_ID}.cfargotunnel.com"

if [[ "$MODE" == "apply" ]]; then
  cloudflared tunnel --origincert "$ORIGIN_CERT" route dns --overwrite-dns \
    "$TUNNEL_ID" "$PUBLIC_HOST" >/dev/null
  echo "[APPLIED] Cloudflare DNS route ensured for ${PUBLIC_HOST}"
fi
