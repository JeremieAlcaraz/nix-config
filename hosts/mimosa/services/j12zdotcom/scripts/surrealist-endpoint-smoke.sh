#!/usr/bin/env bash
set -euo pipefail

: "${CURL_BIN:=curl}"
: "${OPENSSL_BIN:=openssl}"
: "${PYTHON_BIN:=python3}"
: "${SURREALIST_URL:=https://surrealist.jeremiealcaraz.com}"
: "${PUBLIC_NAME:=surrealist.jeremiealcaraz.com}"
: "${MAGICDNS_TARGET:=host.tailnet.example}"

workdir="$(mktemp -d)"
trap 'rm -rf "$workdir"' EXIT
chmod 0700 "$workdir"

request_status() {
  local output="$1"
  shift
  "$CURL_BIN" -sS -o "$output" -w '%{http_code}' "$@"
}

cache_bust="$(date +%s)"
spa_status="$(request_status "$workdir/spa.html" -D "$workdir/spa.headers" "$SURREALIST_URL/?smoke=$cache_bust")"
health_status="$(request_status "$workdir/health" "$SURREALIST_URL/health")"
version_status="$(request_status "$workdir/version" "$SURREALIST_URL/version")"
signin_status="$(request_status "$workdir/signin.html" "$SURREALIST_URL/signin")"
graphql_status="$(request_status "$workdir/graphql" -X POST -H 'Content-Type: application/json' --data '{"query":"{__typename}"}' "$SURREALIST_URL/graphql")"
export_status="$(request_status "$workdir/export" "$SURREALIST_URL/export")"
import_status="$(request_status "$workdir/import" -X POST -H 'Content-Type: application/octet-stream' --data-binary '' "$SURREALIST_URL/import")"

[[ "$spa_status" == 200 ]]
[[ "$health_status" == 200 ]]
[[ "$version_status" == 200 ]]
[[ "$signin_status" == 200 ]]
[[ "$graphql_status" == 400 ]]
[[ "$export_status" == 400 ]]
[[ "$import_status" == 403 ]]
grep -Fq '<div id="root"></div>' "$workdir/spa.html"
grep -Fq '<div id="root"></div>' "$workdir/signin.html"
grep -Fq 'surrealdb-3.0.5' "$workdir/version"
grep -Eqi '^strict-transport-security: max-age=31536000' "$workdir/spa.headers"
grep -Eqi '^x-robots-tag: noindex, nofollow, noarchive' "$workdir/spa.headers"

for attempt in 1 2; do
  websocket_key="$($OPENSSL_BIN rand -base64 16)"
  set +e
  websocket_status="$($CURL_BIN --http1.1 -sS -o "$workdir/websocket-$attempt" -w '%{http_code}' --max-time 2 \
    -H 'Connection: Upgrade' \
    -H 'Upgrade: websocket' \
    -H 'Sec-WebSocket-Version: 13' \
    -H "Sec-WebSocket-Key: $websocket_key" \
    "$SURREALIST_URL/rpc" 2>/dev/null)"
  websocket_rc=$?
  set -e
  [[ "$websocket_status" == 101 ]]
  [[ "$websocket_rc" == 0 || "$websocket_rc" == 28 ]]
done

"$CURL_BIN" -fsS "https://dns.google/resolve?name=$PUBLIC_NAME&type=CNAME" >"$workdir/cname.json"
"$CURL_BIN" -fsS "https://dns.google/resolve?name=$MAGICDNS_TARGET&type=A" >"$workdir/target.json"
"$PYTHON_BIN" - "$workdir/cname.json" "$workdir/target.json" "$MAGICDNS_TARGET" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as handle:
    cname = json.load(handle)
with open(sys.argv[2], encoding="utf-8") as handle:
    target = json.load(handle)
expected = sys.argv[3]
answers = cname.get("Answer", [])
assert any(
    answer.get("type") == 5 and answer.get("data", "").rstrip(".") == expected
    for answer in answers
)
assert target.get("Status") == 3
assert not target.get("Answer")
PY

printf 'Surrealist endpoint smoke passed: SPA, security headers, health, version, RPC reconnect, route boundary and off-tailnet DNS\n'
