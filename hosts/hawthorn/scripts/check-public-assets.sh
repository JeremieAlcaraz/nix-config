#!/usr/bin/env bash
set -euo pipefail

PUBLIC_ORIGIN="${ASSETS_PUBLIC_ORIGIN:-https://assets.jeremiealcaraz.com}"
ASSET_PATH="${ASSETS_SMOKE_PATH:-/blog/productivite-douce/cover.webp}"
PUBLIC_URL="${PUBLIC_ORIGIN%/}${ASSET_PATH}"
PUBLIC_HOST="${PUBLIC_ORIGIN#https://}"
PUBLIC_HOST="${PUBLIC_HOST%%/*}"
DOH_URL="https://cloudflare-dns.com/dns-query?name=${PUBLIC_HOST}&type=A"

for command in curl jq; do
  command -v "$command" >/dev/null || {
    echo "missing required command: $command" >&2
    exit 1
  }
done

tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT
headers="$tmp_dir/headers"
body="$tmp_dir/body"

# Query a public resolver explicitly so a tailnet-local DNS answer cannot make
# this smoke test pass by accident.
dns_json="$(curl -fsS -H 'accept: application/dns-json' "$DOH_URL")"
jq -e '.Status == 0 and ([.Answer[]? | select(.type == 1)] | length > 0)' \
  <<<"$dns_json" >/dev/null || {
    echo "public DNS has no A answer for ${PUBLIC_HOST}" >&2
    exit 1
  }
echo "[OK] public DNS resolves ${PUBLIC_HOST}"

head_status="$(curl -sS -o /dev/null -w '%{http_code}' -I --max-time 20 "$PUBLIC_URL")"
if [[ "$head_status" != "200" ]]; then
  echo "HEAD ${PUBLIC_URL} returned HTTP ${head_status}" >&2
  exit 1
fi
echo "[OK] HEAD returns HTTP 200"

get_status="$(curl -sS -D "$headers" -o "$body" -w '%{http_code}' --max-time 30 "$PUBLIC_URL")"
if [[ "$get_status" != "200" ]]; then
  echo "GET ${PUBLIC_URL} returned HTTP ${get_status}" >&2
  exit 1
fi

content_type="$(awk 'BEGIN{IGNORECASE=1} /^content-type:/{gsub(/\r/, ""); value=$0} END{sub(/^[^:]+:[[:space:]]*/, "", value); print value}' "$headers")"
if [[ "$content_type" != image/webp* ]]; then
  echo "unexpected content type: ${content_type:-missing}" >&2
  exit 1
fi

if [[ ! -s "$body" ]]; then
  echo "downloaded asset is empty" >&2
  exit 1
fi

riff_magic="$(head -c 4 "$body")"
webp_magic="$(dd if="$body" bs=1 skip=8 count=4 2>/dev/null)"
if [[ "$riff_magic" != "RIFF" || "$webp_magic" != "WEBP" ]]; then
  echo "downloaded object is not a WebP RIFF payload" >&2
  exit 1
fi

cache_control="$(awk 'BEGIN{IGNORECASE=1} /^cache-control:/{gsub(/\r/, ""); value=$0} END{sub(/^[^:]+:[[:space:]]*/, "", value); print value}' "$headers")"
if [[ "$cache_control" != *"public"* ]]; then
  echo "public cache policy missing: ${cache_control:-missing}" >&2
  exit 1
fi

bytes="$(wc -c <"$body" | tr -d ' ')"
echo "[OK] GET returns ${content_type}, ${bytes} bytes, cache=${cache_control}"
echo "[OK] public editorial asset smoke passed: ${PUBLIC_URL}"
