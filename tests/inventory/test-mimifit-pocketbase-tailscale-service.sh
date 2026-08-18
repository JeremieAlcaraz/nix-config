#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SERVICES="$ROOT/ops/tailscale/services.json"
DRAIN="$ROOT/scripts/tailscale/ts-service-drain-on-host.sh"
CHECK="$ROOT/hosts/anemone/services/mimifit/check.sh"

fail() { echo "MimiFit PocketBase Tailscale service test failed: $*" >&2; exit 1; }

[[ "$(jq '[.services[] | select(.name == "mimifit-pocketbase")] | length' "$SERVICES")" == "1" ]] || fail "service declaration missing or duplicated"
[[ "$(jq -r '.services[] | select(.name == "mimifit-pocketbase") | .host' "$SERVICES")" == "root@anemone" ]] || fail "wrong service host"
[[ "$(jq -r '.services[] | select(.name == "mimifit-pocketbase") | .port' "$SERVICES")" == "8090" ]] || fail "wrong backend port"
[[ "$(jq -r '.services[] | select(.name == "mimifit-pocketbase") | .autoApproveTag' "$SERVICES")" == "tag:newmachine" ]] || fail "wrong auto-approval boundary"

[[ -x "$DRAIN" ]] || fail "targeted drain helper is not executable"
bash -n "$DRAIN"
grep -Fq 'tailscale serve drain "$SVC"' "$DRAIN" || fail "drain step missing"
grep -Fq 'http|https-insecure) OFF_FLAG="--https=443"' "$DRAIN" || fail "HTTPS endpoint selection missing"
grep -Fq 'tailscale serve --service="$SVC" "$OFF_FLAG" off' "$DRAIN" || fail "targeted endpoint removal missing"
! grep -Fq 'tailscale serve reset' "$DRAIN" || fail "global Serve reset is forbidden"

fake_bin="$(mktemp -d)"
trap 'rm -rf "$fake_bin"' EXIT
cat > "$fake_bin/ssh" <<'EOF'
#!/usr/bin/env bash
echo "unexpected SSH mutation during dry-run" >&2
exit 97
EOF
chmod +x "$fake_bin/ssh"
plan="$(PATH="$fake_bin:$PATH" "$DRAIN" root@anemone mimifit-pocketbase)"
grep -Fq 'action:     drain then remove only this endpoint' <<<"$plan" || fail "dry-run plan is incomplete"
grep -Fq 'preserves:  other Serve services' <<<"$plan" || fail "isolation contract missing"

summary="$(cd "$ROOT" && just --summary)"
grep -qw ts-service-drain <<<"$summary" || fail "just drain recipe missing"
grep -Fq 'tailscale serve get-config --all' "$CHECK" || fail "live service configuration check missing"
grep -Fq 'tailscale funnel status --json' "$CHECK" || fail "Funnel absence check missing"
grep -Fq '127.0.0.1:8090' "$CHECK" || fail "loopback target check missing"

echo "MimiFit PocketBase Tailscale service tests passed"
