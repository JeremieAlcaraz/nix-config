#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HOST="$ROOT/hosts/anemone"
PI_WEB="$HOST/services/mimifit/pi-web"
TELEGRAM="$HOST/services/pi-telegram-channel"
fail() { echo "anemone MimiFit Pi Web test failed: $*" >&2; exit 1; }

for path in \
  "$HOST/scripts/apply-pi-web.sh" \
  "$HOST/scripts/finalize-pi-web.sh" \
  "$HOST/scripts/smoke-pi-web.sh" \
  "$PI_WEB/check.sh" \
  "$PI_WEB/preflight.sh" \
  "$PI_WEB/mimifit-pi-web.service" \
  "$PI_WEB/runtime.env" \
  "$PI_WEB/release.conf" \
  "$PI_WEB/README.md"; do
  [[ -f "$path" ]] || fail "missing ${path#"$ROOT"/}"
done
for path in "$HOST/scripts/apply-pi-web.sh" "$HOST/scripts/finalize-pi-web.sh" "$HOST/scripts/smoke-pi-web.sh" "$PI_WEB/check.sh" "$PI_WEB/preflight.sh"; do
  [[ -x "$path" ]] || fail "script is not executable: ${path#"$ROOT"/}"
  bash -n "$path"
done

fake_bin="$(mktemp -d)"; trap 'rm -rf "$fake_bin"' EXIT
cat >"$fake_bin/tailscale" <<'EOF'
#!/usr/bin/env bash
exit 97
EOF
chmod +x "$fake_bin/tailscale"
plan="$(PATH="$fake_bin:$PATH" "$HOST/scripts/apply-pi-web.sh" dry-run)"
grep -Fq '127.0.0.1:8093 only' <<<"$plan" || fail "stage plan omits loopback boundary"
grep -Fq 'session state' <<<"$plan" || fail "stage plan omits state migration"
finalize="$(PATH="$fake_bin:$PATH" "$HOST/scripts/finalize-pi-web.sh" dry-run)"
grep -Fq 'permanently delete' <<<"$finalize" || fail "finalization plan omits approved cleanup"
smoke="$(PATH="$fake_bin:$PATH" "$HOST/scripts/smoke-pi-web.sh" dry-run)"
grep -Fq 'never call confirmation' <<<"$smoke" || fail "live smoke canonical-write boundary is missing"

summary="$(cd "$ROOT" && just --summary)"
for recipe in anemone-pi-web-stage anemone-pi-web-build anemone-pi-web-finalize anemone-pi-web-check anemone-pi-web-smoke; do
  grep -qw "$recipe" <<<"$summary" || fail "missing just recipe $recipe"
done

source "$PI_WEB/release.conf"
[[ "$MIMIFIT_PI_WEB_SOURCE_REF" =~ ^[0-9a-f]{40}$ ]] || fail "source is not an exact commit"
[[ "$MIMIFIT_PI_WEB_NODE_SHA256" =~ ^[0-9a-f]{64}$ ]] || fail "Node checksum is not pinned"
[[ "$MIMIFIT_PI_WEB_PORT" == 8093 ]] || fail "unexpected Pi Web port"
[[ "$MIMIFIT_PI_WEB_POCKETBASE_URL" == http://127.0.0.1:8090 ]] || fail "PocketBase is not loopback"
[[ "$MIMIFIT_PI_WEB_MODEL" == clover/gpt-5.3-codex-spark ]] || fail "unexpected model"

service="$PI_WEB/mimifit-pi-web.service"
for value in \
  'User=mimifit-pi-web' \
  'Wants=network-online.target mimifit-pocketbase.service' \
  'StateDirectory=mimifit-pi-web' \
  'LoadCredential=clover-api-key:/etc/pi-telegram-channel/clover-api-key' \
  'NoNewPrivileges=true' \
  'ProtectSystem=strict' \
  'CapabilityBoundingSet='; do
  grep -Fqx "$value" "$service" || fail "service contract missing: $value"
done
! grep -Fqx 'Requires=mimifit-pocketbase.service' "$service" || fail "service would stop with PocketBase backups"
grep -Fqx 'MIMIFIT_ASSISTANT_RUNTIME=pi' "$PI_WEB/runtime.env" || fail "runtime is not Pi"
! grep -Eq 'MIMIFIT_ASSISTANT_MODE|OPENAI_API_KEY|OPENAI_MODEL' "$PI_WEB/runtime.env" || fail "legacy model configuration remains"
grep -Fqx 'MIMIFIT_PI_AGENT_DIR=/var/lib/mimifit-pi-web/agent' "$PI_WEB/runtime.env" || fail "state is not isolated"
grep -Fq 'apps/assistants/pi-web' "$HOST/scripts/apply-pi-web.sh" || fail "final workspace path is not deployed"
grep -Fq 'mimifit-pi-web-canary.service' "$HOST/scripts/finalize-pi-web.sh" || fail "canary cleanup is missing"
grep -Fq 'mimifit-assistant.service' "$HOST/scripts/finalize-pi-web.sh" || fail "legacy cleanup is missing"
grep -Fq 'MIMIFIT-PI-WEB-LIVE-SMOKE' "$HOST/scripts/smoke-pi-web.sh" || fail "smoke confirmation is missing"
! grep -Eq '/confirm|CONFIRM_WORKOUT_AI_PROPOSAL' "$HOST/scripts/smoke-pi-web.sh" || fail "smoke contains confirmation"

telegram_service="$TELEGRAM/pi-telegram-channel.service"
grep -Fqx 'Type=exec' "$telegram_service" || fail "Telegram credential startup is unsafe"
grep -Fq '[p]ython3.*pi_telegram_channel' "$TELEGRAM/check.sh" || fail "single poller assertion is missing"
grep -Fq 'mimifit-pi-web.service' "$TELEGRAM/check.sh" || fail "Telegram health ignores final Web runtime"

[[ "$(yq -r '.spec.workloads[] | select(.name == "mimifit") | .ports.assistant' "$HOST/inventory.yaml")" == 8093 ]] || fail "final assistant port is missing"
if rg -n '(sk-[A-Za-z0-9_-]{20,}|cpa_[A-Za-z0-9_-]{8,}|MIMIFIT_POCKETBASE_PASSWORD=)' "$PI_WEB" -g '!check.sh' >/dev/null; then
  fail "credential-like material found"
fi
printf 'anemone MimiFit Pi Web tests: final service, state migration, cleanup and single-poller boundaries passed\n'
