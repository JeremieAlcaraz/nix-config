#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
MODULE="$ROOT/hosts/mimosa/services/j12zdotcom/surrealist-web.nix"
WEBSERVER="$ROOT/hosts/mimosa/services/j12zdotcom/webserver.nix"
SERVICES="$ROOT/ops/tailscale/services.json"
SERVICE_ADD="$ROOT/scripts/tailscale/ts-service-add.py"
SERVE_HOST="$ROOT/scripts/tailscale/ts-serve-on-host.sh"
DRAIN_HOST="$ROOT/scripts/tailscale/ts-service-drain-on-host.sh"
DNS_SCRIPT="$ROOT/hosts/mimosa/services/j12zdotcom/scripts/cloudflare-dns-record-ensure.py"
DNS_TEST="$ROOT/hosts/mimosa/services/j12zdotcom/scripts/cloudflare-dns-record-ensure.test.py"

for file in "$MODULE" "$WEBSERVER" "$SERVICES" "$SERVICE_ADD" "$SERVE_HOST" "$DRAIN_HOST" "$DNS_SCRIPT" "$DNS_TEST"; do
  test -f "$file"
done

bash -n "$SERVE_HOST" "$DRAIN_HOST"
python3 -m py_compile "$SERVICE_ADD" "$DNS_SCRIPT" "$DNS_TEST"
python3 "$DNS_TEST" -q

grep -Fq './surrealist-web.nix' "$WEBSERVER"
grep -Fq 'services.j12zdotcom-surrealist-web.enable = true;' "$WEBSERVER"
grep -Fq -- '--bind 127.0.0.1:8000' "$WEBSERVER"

grep -Fq 'hostName = "${domain}:${toString listenerPort}";' "$MODULE"
grep -Fq 'listenAddresses = [ "127.0.0.1" ];' "$MODULE"
grep -Fq 'useACMEHost = domain;' "$MODULE"
grep -Fq 'auto_https disable_redirects' "$MODULE"
grep -Fq 'dnsProvider = "cloudflare";' "$MODULE"
grep -Fq 'CF_DNS_API_TOKEN_FILE' "$MODULE"
grep -Fq '@surrealdb path /rpc /version /health /import /export /graphql /ml/import /ml/export/*' "$MODULE"
grep -Fq 'reverse_proxy 127.0.0.1:8000' "$MODULE"
grep -Fq 'try_files {path} /index.html' "$MODULE"
grep -Fq 'X-Robots-Tag "noindex, nofollow, noarchive"' "$MODULE"
grep -Fq 'Strict-Transport-Security "max-age=31536000"' "$MODULE"
grep -Fq -- '--content ${tailscaleServiceIPv4}' "$MODULE"

if grep -Eq '@surrealdb path .*(/signin|/signup|/sql)' "$MODULE"; then
  echo "forbidden SurrealDB route present in the proxy allowlist" >&2
  exit 1
fi
if [[ "$(grep -Fc 'reverse_proxy 127.0.0.1:8000' "$MODULE")" != 1 ]]; then
  echo "expected exactly one selective SurrealDB reverse proxy" >&2
  exit 1
fi

python3 - "$SERVICES" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as handle:
    payload = json.load(handle)
services = {service["name"]: service for service in payload["services"]}
surrealist = services["j12z-surrealist"]
assert surrealist == {
    "name": "j12z-surrealist",
    "host": "mimosa",
    "port": 8443,
    "autoApproveTag": "tag:newmachine",
    "mode": "tcp",
}, surrealist
assert services["j12z-surrealdb"]["port"] == 8000
assert services["j12z-surrealdb"]["servePort"] == 8000
PY

grep -Fq 'choices=["http", "https-insecure", "tls-terminated-tcp", "tcp", "unix"]' "$SERVICE_ADD"
grep -Fq 'TAILSCALE=(sudo -n tailscale)' "$SERVE_HOST"
grep -Fq 'timeout 5 bash -c "</dev/tcp/127.0.0.1/${PORT}"' "$SERVE_HOST"
grep -Fq 'SERVE_ARGS=(--tcp=443 "tcp://127.0.0.1:${PORT}")' "$SERVE_HOST"
grep -Fq 'ERROR: tailscale serve failed for ${SVC} with exit code ${SERVE_RC}' "$SERVE_HOST"
grep -Fq 'tcp) OFF_FLAG="--tcp=443"' "$DRAIN_HOST"

printf 'Mimosa Surrealist endpoint contract tests passed\n'
