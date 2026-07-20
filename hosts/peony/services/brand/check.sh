#!/usr/bin/env bash
set -euo pipefail

PORT="${BRAND_PORT:-3006}"
PB_PORT="${BRAND_PB_PORT:-8090}"
PB_URL="http://127.0.0.1:${PB_PORT}/api/health"
HEALTH_URL="http://127.0.0.1:${PORT}/api/health"
ROOT_URL="http://127.0.0.1:${PORT}/"
PROXIED_PB_URL="http://127.0.0.1:${PORT}/pb/api/health"
ITEMS_URL="http://127.0.0.1:${PORT}/pb/api/collections/items/records?page=1&perPage=1&filter=templateKey%20%3D%20%27brandboard%27&sort=-lastSeen"
TAGS_URL="http://127.0.0.1:${PORT}/pb/api/collections/tags/records?page=1&perPage=1&skipTotal=1&filter=templateKey%20%3D%20%27brandboard%27&sort=name"
BUNDLE_DIR="/opt/daisy-apps/brand/app/dist/assets"

for name_url in "pocketbase ${PB_URL}" "brand-health ${HEALTH_URL}" "brand-root ${ROOT_URL}" "proxied-pocketbase ${PROXIED_PB_URL}"; do
  name="${name_url%% *}"
  url="${name_url#* }"
  echo "Checking ${name}: ${url}"
  code="$(curl -s -o "/tmp/${name}-check.out" -w '%{http_code}' --max-time 10 "${url}")"
  if [[ "${code}" != "200" ]]; then
    echo "Unexpected ${name} HTTP status: ${code}" >&2
    head -40 "/tmp/${name}-check.out" >&2 || true
    exit 1
  fi
done

check_collection() {
  local name="$1"
  local url="$2"
  local output="/tmp/${name}-check.out"
  local code

  echo "Checking ${name}: ${url}"
  code="$(curl -s -o "${output}" -w '%{http_code}' --max-time 10 "${url}")"
  if [[ "${code}" != "200" ]]; then
    echo "Unexpected ${name} HTTP status: ${code}" >&2
    head -40 "${output}" >&2 || true
    exit 1
  fi

  node - "${output}" <<'NODE'
const fs = require("node:fs");
const payload = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
if (!Array.isArray(payload.items)) {
  throw new Error("PocketBase list response has no items array");
}
NODE
}

check_collection "brand-items" "${ITEMS_URL}"
check_collection "brand-tags" "${TAGS_URL}"

if grep -R -Fq "http://localhost:8090" "${BUNDLE_DIR}"; then
  echo "Brand frontend bundle still targets localhost:8090 instead of the /pb proxy" >&2
  exit 1
fi

echo "OK: Brand, PocketBase, and the production proxy returned HTTP 200; bundle has no localhost PocketBase URL"
