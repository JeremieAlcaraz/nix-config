#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
APPLY="$ROOT/hosts/camellia/scripts/apply.sh"
SERVICE="$ROOT/hosts/camellia/services/j12z-admin"

bash -n "$APPLY" "$ROOT/hosts/camellia/scripts/check.sh" "$ROOT/hosts/camellia/scripts/provision.sh" "$ROOT/hosts/camellia/scripts/rename-tailscale.sh"
grep -Fq 'SERVICE_DIR="${HOST_DIR}/services/j12z-admin"' "$APPLY"
grep -Fq 'cp "${SERVICE_DIR}/Caddyfile"' "$APPLY"
grep -Fq 'cp "${SERVICE_DIR}/cert-alert/admin-cert-expiry-check.sh"' "$APPLY"
grep -Fq 'CAMELLIA_XCADDY_VERSION:-v0.4.6' "$APPLY"
! grep -q 'xcaddy@latest' "$APPLY"
test -f "$SERVICE/Caddyfile.certification"
grep -Fq 'http://127.0.0.1:18080' "$SERVICE/Caddyfile.certification"
grep -Fq 'reverse_proxy http://127.0.0.1:13000' "$SERVICE/Caddyfile.certification"
grep -Fq 'root * /srv/j12z-admin-cert/current' "$SERVICE/Caddyfile.certification"

printf 'Camellia reconstruction contract tests passed\n'
