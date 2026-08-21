#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HOST="$ROOT/hosts/anemone"
CANARY="$HOST/services/mimifit/pi-web-canary"
TELEGRAM="$HOST/services/pi-telegram-channel"
fail() { echo "anemone MimiFit Pi canary test failed: $*" >&2; exit 1; }

for path in \
  "$HOST/scripts/apply-pi-web-canary.sh" \
  "$HOST/scripts/cutover-pi-web-canary.sh" \
  "$HOST/scripts/cutover-pi-web-production.sh" \
  "$HOST/scripts/smoke-pi-web-canary.sh" \
  "$CANARY/check.sh" \
  "$CANARY/preflight.sh" \
  "$CANARY/mimifit-pi-web-canary.service" \
  "$CANARY/canary.env" \
  "$CANARY/release.conf" \
  "$CANARY/README.md"; do
  [[ -f "$path" ]] || fail "missing ${path#"$ROOT"/}"
done
for path in "$HOST/scripts/apply-pi-web-canary.sh" "$HOST/scripts/cutover-pi-web-canary.sh" "$HOST/scripts/cutover-pi-web-production.sh" "$HOST/scripts/smoke-pi-web-canary.sh" "$CANARY/check.sh" "$CANARY/preflight.sh"; do
  [[ -x "$path" ]] || fail "script is not executable: ${path#"$ROOT"/}"
  bash -n "$path"
done
bash -n "$TELEGRAM/deploy-remote.sh"
bash -n "$HOST/scripts/cutover-pi-telegram-channel.sh"

fake_bin="$(mktemp -d)"
trap 'rm -rf "$fake_bin"' EXIT
cat >"$fake_bin/tailscale" <<'EOF'
#!/usr/bin/env bash
echo "remote mutation attempted during dry-run" >&2
exit 97
EOF
chmod +x "$fake_bin/tailscale"
plan="$(PATH="$fake_bin:$PATH" "$HOST/scripts/apply-pi-web-canary.sh" dry-run)"
grep -Fq '127.0.0.1:8093 only' <<<"$plan" || fail "dry-run omits loopback boundary"
grep -Fq 'left disabled and stopped' <<<"$plan" || fail "dry-run omits stopped stage state"
grep -Fq 'PocketBase' <<<"$plan" || fail "dry-run omits PocketBase boundary"
grep -Fq 'no Tailscale route' <<<"$plan" || fail "dry-run omits publication boundary"
grep -Fq 'No SSH, build, service, secret, Tailscale or data mutation' <<<"$plan" || fail "dry-run mutation boundary is unclear"
cutover_plan="$(PATH="$fake_bin:$PATH" "$HOST/scripts/cutover-pi-web-canary.sh" dry-run)"
grep -Fq 'MIMIFIT-PI-WEB-CANARY' <<<"$cutover_plan" || fail "canary confirmation is undocumented"
production_plan="$(PATH="$fake_bin:$PATH" "$HOST/scripts/cutover-pi-web-production.sh" dry-run)"
grep -Fq '127.0.0.1:8093' <<<"$production_plan" || fail "production cutover omits the Pi backend"
grep -Fq 'stop/disable legacy only after public success' <<<"$production_plan" || fail "production cutover omits the rollback boundary"
smoke_plan="$(PATH="$fake_bin:$PATH" "$HOST/scripts/smoke-pi-web-canary.sh" dry-run)"
grep -Fq 'MIMIFIT-PI-WEB-LIVE-SMOKE' <<<"$smoke_plan" || fail "live smoke confirmation is undocumented"
grep -Fq 'never call confirmation' <<<"$smoke_plan" || fail "live smoke canonical-write boundary is missing"

summary="$(cd "$ROOT" && just --summary)"
for recipe in anemone-pi-web-canary-stage anemone-pi-web-canary-build anemone-pi-web-canary-cutover anemone-pi-web-production-cutover anemone-pi-web-canary-check anemone-pi-web-canary-smoke; do
  grep -qw "$recipe" <<<"$summary" || fail "missing just recipe $recipe"
done

# shellcheck disable=SC1091
source "$CANARY/release.conf"
[[ "$MIMIFIT_PI_WEB_SOURCE_REF" =~ ^[0-9a-f]{40}$ ]] || fail "canary source is not an exact commit"
[[ "$MIMIFIT_PI_WEB_NODE_SHA256" =~ ^[0-9a-f]{64}$ ]] || fail "Node.js checksum is not pinned"
[[ "$MIMIFIT_PI_WEB_PORT" == 8093 ]] || fail "unexpected canary port"
[[ "$MIMIFIT_PI_WEB_POCKETBASE_URL" == http://127.0.0.1:8090 ]] || fail "canary PocketBase is not loopback"
[[ "$MIMIFIT_PI_WEB_MODEL" == clover/gpt-5.3-codex-spark ]] || fail "unexpected canary model"
# shellcheck disable=SC1091
source "$TELEGRAM/release.conf"
[[ "$PI_TELEGRAM_MIMIFIT_SOURCE_REF" == "$MIMIFIT_PI_WEB_SOURCE_REF" ]] || fail "Web and Telegram do not pin the same MimiFit product release"

service="$CANARY/mimifit-pi-web-canary.service"
for value in \
  'User=mimifit-pi-web-canary' \
  'Wants=network-online.target mimifit-pocketbase.service' \
  'StateDirectory=mimifit-pi-web-canary' \
  'LoadCredential=clover-api-key:/etc/pi-telegram-channel/clover-api-key' \
  'NoNewPrivileges=true' \
  'ProtectSystem=strict' \
  'CapabilityBoundingSet='; do
  grep -Fqx "$value" "$service" || fail "canary service contract missing: $value"
done
! grep -Fqx 'Requires=mimifit-pocketbase.service' "$service" || fail "canary would stop during PocketBase backups"
grep -Fqx 'MIMIFIT_ASSISTANT_RUNTIME=pi' "$CANARY/canary.env" || fail "canary runtime is not Pi"
grep -Fqx 'MIMIFIT_PI_AGENT_DIR=/var/lib/mimifit-pi-web-canary/agent' "$CANARY/canary.env" || fail "canary state is not isolated"
grep -Fq 'http://127.0.0.1:5173,http://localhost:5173,https://host.tailnet.example' "$CANARY/canary.env" || fail "canary test origins are missing or unbounded"
grep -Fq 'refusing to stage over an active canary' "$HOST/scripts/apply-pi-web-canary.sh" || fail "active canary stage refusal is missing"
grep -Fq 'production PIDs unchanged' "$HOST/scripts/apply-pi-web-canary.sh" || fail "production PID evidence is missing"
grep -Fq 'no Tailscale route' "$HOST/scripts/apply-pi-web-canary.sh" || fail "stage publication boundary is missing"
grep -Fq 'systemctl restart "$service"' "$HOST/scripts/cutover-pi-web-canary.sh" || fail "restart rehearsal is missing"
grep -Fq 'MIMIFIT-PI-WEB-CANARY' "$HOST/scripts/cutover-pi-web-canary.sh" || fail "cutover confirmation is missing"
grep -Fq 'MIMIFIT-PI-WEB-PRODUCTION' "$HOST/scripts/cutover-pi-web-production.sh" || fail "production cutover confirmation is missing"
grep -Fq 'restore_legacy' "$HOST/scripts/cutover-pi-web-production.sh" || fail "production rollback path is missing"
grep -Fq 'systemctl disable --now mimifit-assistant.service' "$HOST/scripts/cutover-pi-web-production.sh" || fail "legacy runtime is not stopped after cutover"
grep -Fq 'MIMIFIT-PI-WEB-LIVE-SMOKE' "$HOST/scripts/smoke-pi-web-canary.sh" || fail "live smoke confirmation is missing"
! grep -Eq '/confirm|CONFIRM_WORKOUT_AI_PROPOSAL' "$HOST/scripts/smoke-pi-web-canary.sh" || fail "live smoke contains a canonical confirmation path"
grep -Fq 'REJECT_WORKOUT_AI_PROPOSAL' "$HOST/scripts/smoke-pi-web-canary.sh" || fail "safe rejection cleanup is missing"
grep -Fq 'emergency rejection attempted' "$HOST/scripts/smoke-pi-web-canary.sh" || fail "pending live-smoke proposal cleanup is missing"

telegram_service="$TELEGRAM/pi-telegram-channel.service"
grep -Fqx 'Type=exec' "$telegram_service" || fail "Telegram credentials can race with ExecStartPost unless Type=exec is used"
! grep -Fqx 'Type=simple' "$telegram_service" || fail "Telegram service retains the credential-unsafe simple service type"
grep -Fqx 'Wants=network-online.target mimifit-pocketbase.service' "$telegram_service" || fail "Telegram soft PocketBase dependency is missing"
! grep -Fqx 'Requires=mimifit-pocketbase.service' "$telegram_service" || fail "Telegram would stop during PocketBase backups"
grep -Fq 'refusing to replace active production service during stage' "$TELEGRAM/deploy-remote.sh" || fail "active Telegram staging refusal is missing"
grep -Fq 'rollback-pre-unified' "$TELEGRAM/deploy-remote.sh" || fail "previous Telegram artifact preservation is missing"
grep -Fq 'export CI=true' "$TELEGRAM/deploy-remote.sh" || fail "non-interactive pnpm convergence is missing"
grep -Fq 'DEPLOY_READY' "$TELEGRAM/deploy-remote.sh" || fail "partial Telegram product release guard is missing"
grep -Fq 'PREFLIGHT_SHA=' "$HOST/scripts/apply-pi-telegram-channel.sh" || fail "Telegram release identity ignores injected preflight changes"
grep -Fq -- '-pre${PREFLIGHT_SHA:0:12}-node' "$HOST/scripts/apply-pi-telegram-channel.sh" || fail "Telegram release path is not preflight-immutable"
grep -Fq 'previous Telegram runtime artifacts restored' "$HOST/scripts/cutover-pi-telegram-channel.sh" || fail "Telegram artifact rollback is missing"
grep -Fq 'poller remains stopped and disabled' "$HOST/scripts/cutover-pi-telegram-channel.sh" || fail "Telegram rollback could restart the old poller"
grep -Fq "== 1" "$HOST/scripts/cutover-pi-telegram-channel.sh" || fail "single-poller assertion is missing"
grep -Fq "[p]ython3.*pi_telegram_channel" "$HOST/scripts/cutover-pi-telegram-channel.sh" || fail "poller assertion can match its own pgrep command"
grep -Fq "[p]ython3.*pi_telegram_channel" "$TELEGRAM/check.sh" || fail "poller health check can match its own pgrep command"
grep -Fq '.pi/extensions/mimifit/index.ts' "$HOST/scripts/cutover-pi-telegram-channel.sh" || fail "unified extension gate is missing"

[[ "$(yq -r '.spec.workloads[] | select(.name == "mimifit") | .ports.pi_web_canary' "$HOST/inventory.yaml")" == 8093 ]] || fail "canary inventory port is missing"
grep -Fq 'exactly one production poller' "$ROOT/../mimifit/docs/assistant-canary.md" 2>/dev/null || true
grep -Fq 'loopback-only' "$CANARY/README.md" || fail "canary isolation is undocumented"
grep -Fq 'soft `Wants` dependency' "$TELEGRAM/README.md" || fail "Telegram backup survival is undocumented"

if rg -n '(sk-[A-Za-z0-9_-]{20,}|cpa_[A-Za-z0-9_-]{8,}|MIMIFIT_POCKETBASE_PASSWORD=)' "$CANARY" -g '!check.sh' >/dev/null; then
  fail "credential-like material found in canary declaration"
fi

printf 'anemone MimiFit Pi canary tests: isolation, dry-run, shared release, restart, rollback and single-poller gates passed\n'
