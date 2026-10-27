#!/usr/bin/env bash
# shellcheck disable=SC2016 # Literal deployment contracts are asserted below.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SERVICE_DIR="$ROOT/hosts/heather/services/mimihome"
SERVICES="$ROOT/ops/tailscale/services.json"
fail() { echo "mimihome-publication test failed: $*" >&2; exit 1; }

for script in publish-private.sh check-publication.sh; do
  [[ -x "$SERVICE_DIR/$script" ]] || fail "missing executable $script"
done

service="$(jq -ec '[.services[] | select(.name == "mimihome")] | if length == 1 then .[0] else error("expected exactly one mimihome service") end' "$SERVICES")"
[[ "$(jq -r .host <<<"$service")" == root@heather ]] || fail "wrong host"
[[ "$(jq -r .port <<<"$service")" == 5173 ]] || fail "wrong backend port"
[[ "$(jq -r .autoApproveTag <<<"$service")" == tag:newmachine ]] || fail "wrong auto-approver tag"
[[ "$(jq -r .transport <<<"$service")" == tailscale-ssh ]] || fail "wrong transport"
[[ "$(jq -r '.mode // "http"' <<<"$service")" == http ]] || fail "wrong Serve mode"
[[ "$(jq -c '.accessSources' <<<"$service")" == '["autogroup:members","192.0.2.20","192.0.2.20"]' ]] || fail "MimiHome must allow members plus Petunia and Freesia only"

grep -Fq 'MIMIHOME-TAILSCALE-HEATHER' "$SERVICE_DIR/publish-private.sh" || fail "exact confirmation missing"
grep -Fq -- '--service "$SERVICE" --apply' "$SERVICE_DIR/publish-private.sh" || fail "targeted policy sync missing"
grep -Fq 'ts-service-ensure.py" "$SERVICE" 443' "$SERVICE_DIR/publish-private.sh" || fail "service ensure missing"
grep -Fq 'ts-serve-on-host.sh" "$HOST" "$SERVICE" "$BACKEND_PORT" http tailscale-ssh' "$SERVICE_DIR/publish-private.sh" || fail "Serve apply missing"
grep -Fq '.services["svc:mimihome"].endpoints["tcp:443"] == "http://127.0.0.1:5173"' "$SERVICE_DIR/check-publication.sh" || fail "exact Serve config check missing"
grep -Fq 'https://host.tailnet.example' "$SERVICE_DIR/check-publication.sh" || fail "stable URL check missing"
grep -Fq '127\.0\.0\.1:' "$SERVICE_DIR/check-publication.sh" || fail "loopback listener check missing"
grep -Fq '/api/health' "$SERVICE_DIR/check-publication.sh" || fail "same-origin API check missing"
grep -Fq '/saved' "$SERVICE_DIR/check-publication.sh" || fail "SPA route check missing"
grep -Fq 'for _ in $(seq 1 90)' "$SERVICE_DIR/check-publication.sh" || fail "service propagation retry missing"
grep -Fq 'check-publication.sh' "$ROOT/hosts/heather/scripts/check.sh" || fail "host check integration missing"

if grep -R -E 'tailscale (serve|up) (reset|--reset)|tailscale serve reset' "$SERVICE_DIR" >/dev/null; then
  fail "global Tailscale reset is forbidden"
fi
grep -Fq 'Ne jamais utiliser `tailscale serve reset`' "$ROOT/hosts/heather/runbook.md" || fail "targeted rollback warning missing"
if grep -R -Ei 'funnel.*mimihome|mimihome.*funnel' "$SERVICE_DIR" "$ROOT/ops/tailscale/services.json" >/dev/null; then
  fail "Mimihome must not use Funnel"
fi

"$SERVICE_DIR/publish-private.sh" dry-run | grep -Fq 'No Tailscale policy'
if "$SERVICE_DIR/publish-private.sh" apply wrong >/dev/null 2>&1; then fail "wrong confirmation accepted"; fi
rg -q '^mimihome-publication-apply' "$ROOT/justfile" || fail "apply recipe missing"
rg -q '^mimihome-publication-check' "$ROOT/justfile" || fail "check recipe missing"
printf 'mimihome-publication tests: service declaration, targeted apply, private HTTPS, same-origin and rollback guards passed\n'
