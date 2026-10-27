#!/usr/bin/env bash
# shellcheck disable=SC2016 # Literal deployment contracts are asserted below.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SERVICE_DIR="$ROOT/hosts/jonquil/services/mimijob"
SERVICES="$ROOT/ops/tailscale/services.json"
fail() { echo "mimijob-publication test failed: $*" >&2; exit 1; }

for script in publish-private.sh check-publication.sh; do
  [[ -x "$SERVICE_DIR/$script" ]] || fail "missing executable $script"
done

service="$(jq -ec '[.services[] | select(.name == "mimijob")] | if length == 1 then .[0] else error("expected exactly one mimijob service") end' "$SERVICES")"
[[ "$(jq -r .host <<<"$service")" == root@jonquil ]] || fail "wrong host"
[[ "$(jq -r .port <<<"$service")" == 5174 ]] || fail "wrong backend port"
[[ "$(jq -r .autoApproveTag <<<"$service")" == tag:newmachine ]] || fail "wrong auto-approver tag"
[[ "$(jq -r .transport <<<"$service")" == tailscale-ssh ]] || fail "wrong transport"
[[ "$(jq -r '.mode // "http"' <<<"$service")" == http ]] || fail "wrong Serve mode"
[[ "$(jq -c .accessSources <<<"$service")" == '["autogroup:members","192.0.2.20"]' ]] || fail "unexpected access scope"

PUBLISH="$SERVICE_DIR/publish-private.sh"
CHECK="$SERVICE_DIR/check-publication.sh"
grep -Fq 'MIMIJOB-TAILSCALE-JONQUIL' "$PUBLISH" || fail "exact confirmation missing"
grep -Fq 'git -C "$ROOT" diff --quiet' "$PUBLISH" || fail "tracked checkout guard missing"
grep -Fq -- '--service "$SERVICE" --apply' "$PUBLISH" || fail "targeted policy sync missing"
grep -Fq 'ts-service-ensure.py" "$SERVICE" 443' "$PUBLISH" || fail "service ensure missing"
grep -Fq 'ts-serve-on-host.sh" "$HOST" "$SERVICE" "$BACKEND_PORT" http tailscale-ssh' "$PUBLISH" || fail "Serve apply missing"
grep -Fq '.services["svc:mimijob"].endpoints["tcp:443"] == "http://127.0.0.1:5174"' "$CHECK" || fail "exact Serve config check missing"
grep -Fq 'https://host.tailnet.example' "$CHECK" || fail "stable URL check missing"
grep -Fq 'for port in 5174 8092 8093' "$CHECK" || fail "loopback listener checks missing"
grep -Fq '/api/health' "$CHECK" || fail "same-origin PocketBase check missing"
grep -Fq '/api/models' "$CHECK" || fail "same-origin assistant check missing"
grep -Fq '/offres' "$CHECK" || fail "SPA route check missing"
grep -Fq 'new WebSocket(process.env.WSS_URL, "vite-hmr")' "$CHECK" || fail "real WSS handshake missing"
grep -Fq 'systemctl is-active --quiet mimijob-restic-backup.timer' "$CHECK" || fail "certified backup prerequisite missing"
grep -Fq 'for _ in $(seq 1 90)' "$CHECK" || fail "service propagation retry missing"
grep -Fq 'check-publication.sh' "$ROOT/hosts/jonquil/scripts/check.sh" || fail "host check integration missing"

if grep -R -E 'tailscale (serve|up) (reset|--reset)|tailscale serve reset' "$PUBLISH" "$CHECK" >/dev/null; then
  fail "global Tailscale reset is forbidden"
fi
if grep -R -E '(^|[[:space:]])tailscale funnel([[:space:]]|$)' "$PUBLISH" "$CHECK" >/dev/null; then
  fail "Tailscale Funnel is forbidden"
fi

"$PUBLISH" dry-run | grep -Fq 'No Tailscale policy'
if "$PUBLISH" apply wrong >/dev/null 2>&1; then fail "wrong confirmation accepted"; fi
for recipe in publication-apply publication-check publication-test; do
  rg -q "^mimijob-${recipe}" "$ROOT/justfile" || fail "missing just recipe mimijob-$recipe"
done
shellcheck "$PUBLISH" "$CHECK"
printf 'mimijob-publication tests: private service declaration, targeted apply, HTTPS, same-origin API, WSS and rollback guards passed\n'
