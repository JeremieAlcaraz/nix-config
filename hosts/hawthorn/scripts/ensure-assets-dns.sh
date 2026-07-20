#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
ZONE_NAME="${CLOUDFLARE_ZONE:-jeremiealcaraz.com}"
RECORD_NAME="${ASSETS_PUBLIC_HOST:-assets.jeremiealcaraz.com}"
TUNNEL_ID="${HAWTHORN_TUNNEL_ID:-2e8721a4-346c-4d77-9e71-5473270da049}"
TUNNEL_TARGET="${TUNNEL_ID}.cfargotunnel.com"
API_BASE="https://api.cloudflare.com/client/v4"

case "$MODE" in
  dry-run|apply) ;;
  *)
    echo "usage: $0 [dry-run|apply]" >&2
    exit 2
    ;;
esac

for command in curl jq; do
  command -v "$command" >/dev/null || {
    echo "missing required command: $command" >&2
    exit 1
  }
done

if [[ -z "${CLOUDFLARE_API_TOKEN:-}" ]]; then
  echo "CLOUDFLARE_API_TOKEN is required" >&2
  exit 1
fi

auth=(-H "Authorization: Bearer ${CLOUDFLARE_API_TOKEN}" -H "Content-Type: application/json")
zone_json="$(curl -fsS "${auth[@]}" "${API_BASE}/zones?name=${ZONE_NAME}")"
zone_id="$(jq -r '.result[0].id // empty' <<<"$zone_json")"
if [[ -z "$zone_id" ]]; then
  echo "Cloudflare zone not found: $ZONE_NAME" >&2
  exit 1
fi

record_json="$(curl -fsS "${auth[@]}" "${API_BASE}/zones/${zone_id}/dns_records?name=${RECORD_NAME}")"
record_id="$(jq -r '.result[0].id // empty' <<<"$record_json")"
current_type="$(jq -r '.result[0].type // empty' <<<"$record_json")"
current_content="$(jq -r '.result[0].content // empty' <<<"$record_json")"
current_proxied="$(jq -r '.result[0].proxied // false' <<<"$record_json")"

payload="$(jq -n \
  --arg type CNAME \
  --arg name "$RECORD_NAME" \
  --arg content "$TUNNEL_TARGET" \
  --arg comment "Managed by infra hosts/hawthorn/scripts/ensure-assets-dns.sh (#601)" \
  '{type:$type,name:$name,content:$content,ttl:1,proxied:true,comment:$comment}')"

if [[ "$current_type" == "CNAME" && "$current_content" == "$TUNNEL_TARGET" && "$current_proxied" == "true" ]]; then
  echo "[OK] ${RECORD_NAME} already targets the Hawthorn Cloudflare tunnel"
  exit 0
fi

if [[ -z "$record_id" ]]; then
  echo "[PLAN] create proxied CNAME ${RECORD_NAME} -> ${TUNNEL_TARGET}"
  if [[ "$MODE" == "apply" ]]; then
    curl -fsS -X POST "${auth[@]}" --data "$payload" \
      "${API_BASE}/zones/${zone_id}/dns_records" >/dev/null
    echo "[APPLIED] created ${RECORD_NAME}"
  fi
else
  echo "[PLAN] update ${RECORD_NAME} to proxied CNAME -> ${TUNNEL_TARGET}"
  if [[ "$MODE" == "apply" ]]; then
    curl -fsS -X PUT "${auth[@]}" --data "$payload" \
      "${API_BASE}/zones/${zone_id}/dns_records/${record_id}" >/dev/null
    echo "[APPLIED] updated ${RECORD_NAME}"
  fi
fi
