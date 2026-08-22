#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HOST="$ROOT/hosts/anemone"
PI_WEB="$HOST/services/mimifit/pi-web"
TELEGRAM="$HOST/services/pi-telegram-channel"
APPLY="$HOST/scripts/apply-pi-web.sh"
fail() { echo "anemone MimiFit Pi Web test failed: $*" >&2; exit 1; }

for path in \
  "$APPLY" \
  "$HOST/scripts/smoke-pi-web.sh" \
  "$PI_WEB/check.sh" \
  "$PI_WEB/preflight.sh" \
  "$PI_WEB/stage-update-remote.sh" \
  "$PI_WEB/apply-update-remote.sh" \
  "$PI_WEB/rollback-update-remote.sh" \
  "$PI_WEB/finalize-update-remote.sh" \
  "$PI_WEB/mimifit-pi-web.service" \
  "$PI_WEB/runtime.env" \
  "$PI_WEB/release.conf" \
  "$PI_WEB/README.md"; do
  [[ -f "$path" ]] || fail "missing ${path#"$ROOT"/}"
done
[[ ! -e "$HOST/scripts/finalize-pi-web.sh" ]] || fail "consumed finalization script remains"
for path in "$APPLY" "$HOST/scripts/smoke-pi-web.sh" "$PI_WEB/check.sh" "$PI_WEB/preflight.sh" "$PI_WEB"/*-update-remote.sh; do
  [[ -x "$path" ]] || fail "script is not executable: ${path#"$ROOT"/}"
  bash -n "$path"
done

fake_bin="$(mktemp -d)"; trap 'rm -rf "$fake_bin"' EXIT
cat >"$fake_bin/tailscale" <<'EOF'
#!/usr/bin/env bash
echo "remote mutation attempted during dry-run" >&2
exit 97
EOF
chmod +x "$fake_bin/tailscale"
plan="$(PATH="$fake_bin:$PATH" "$APPLY" dry-run)"
grep -Fq '127.0.0.1:8093 only' <<<"$plan" || fail "plan omits loopback boundary"
grep -Fq '/var/lib/mimifit-pi-web/agent (preserved in place)' <<<"$plan" || fail "plan omits state preservation"
grep -Fq 'current service stays' <<<"$plan" || fail "plan omits zero-downtime staging"
grep -Fq 'restores on failure' <<<"$plan" || fail "plan omits rollback"
if PATH="$fake_bin:$PATH" "$APPLY" apply WRONG >/dev/null 2>&1; then
  fail "production apply accepted an invalid confirmation"
fi

cat >"$fake_bin/tailscale" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$FAKE_CALLS"
cat >/dev/null || true
exit 0
EOF
cat >"$fake_bin/curl" <<'EOF'
#!/usr/bin/env bash
[[ "${FAKE_PUBLIC_FAIL:-0}" != 1 ]] || exit 22
printf '{"status":"ok","runtime":"pi","canonicalWritesAllowed":false}\n'
EOF
chmod +x "$fake_bin/curl"
calls="$fake_bin/calls"
FAKE_CALLS="$calls" PATH="$fake_bin:$PATH" "$APPLY" apply MIMIFIT-PI-WEB-PRODUCTION-UPDATE >/dev/null
[[ "$(wc -l <"$calls" | tr -d ' ')" == 2 ]] || fail "successful apply did not switch then finalize"
[[ "$(grep -c 'flock -n' "$calls")" == 2 ]] || fail "successful apply phases do not share the deployment lock"
: >"$calls"
if FAKE_CALLS="$calls" FAKE_PUBLIC_FAIL=1 PATH="$fake_bin:$PATH" "$APPLY" apply MIMIFIT-PI-WEB-PRODUCTION-UPDATE >/dev/null 2>&1; then
  fail "apply ignored public health failure"
fi
[[ "$(wc -l <"$calls" | tr -d ' ')" == 3 ]] || fail "public health failure did not inspect and invoke remote rollback"
[[ "$(grep -c 'flock -n' "$calls")" == 2 ]] || fail "failed apply and rollback do not share the deployment lock"
: >"$calls"
FAKE_CALLS="$calls" PATH="$fake_bin:$PATH" "$APPLY" rollback MIMIFIT-PI-WEB-PRODUCTION-UPDATE >/dev/null
[[ "$(grep -c 'flock -n' "$calls")" == 1 ]] || fail "explicit rollback is not locked"

"$ROOT/tests/inventory/test-anemone-pi-web-update-state-machine.sh"

summary="$(cd "$ROOT" && just --summary)"
for recipe in anemone-pi-web-stage anemone-pi-web-build anemone-pi-web-apply anemone-pi-web-check anemone-pi-web-smoke; do
  grep -qw "$recipe" <<<"$summary" || fail "missing just recipe $recipe"
done
! grep -qw 'anemone-pi-web-finalize' <<<"$summary" || fail "one-shot finalization recipe remains"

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

for required in \
  'MIMIFIT-PI-WEB-PRODUCTION-UPDATE' \
  'flock -n' \
  'rollback_remote' \
  'CRITICAL: Pi Web rollback failed' \
  'current production service and boundary PIDs are unchanged'; do
  grep -Fq "$required" "$APPLY" || fail "steady-state orchestration gate missing: $required"
done
for required in \
  'mkdir -m 0700 "$rollback"' \
  'refusing Pi Web apply: an update rollback is already armed' \
  'target" == "$base/releases/$expected_rid"'; do
  grep -Fq "$required" "$PI_WEB/apply-update-remote.sh" || fail "remote apply gate missing: $required"
done
for required in \
  'systemctl start "$service"' \
  '[[ "$healthy" == 1 ]]' \
  'Recovery evidence is removed only after'; do
  grep -Fq "$required" "$PI_WEB/rollback-update-remote.sh" || fail "remote rollback gate missing: $required"
done
for boundary in mimifit-pocketbase.service pi-telegram-channel.service caddy.service; do
  rg -l "systemctl show -p MainPID --value $boundary" "$PI_WEB"/*-update-remote.sh >/dev/null || fail "PID boundary missing: $boundary"
done
! grep -Eq 'rm -rf /var/lib/mimifit-pi-web/agent|cp -a .*/agent' "$APPLY" || fail "update path replaces or merges Web session state"
! rg -n 'mimifit-pi-web-canary|mimifit-assistant\.service' "$HOST/scripts" "$HOST/services/mimifit" "$HOST/README.md" "$HOST/runbook.md" >/dev/null || fail "post-cutover service reference remains"

grep -Fq 'MIMIFIT-PI-WEB-LIVE-SMOKE' "$HOST/scripts/smoke-pi-web.sh" || fail "smoke confirmation is missing"
! grep -Eq '/confirm|CONFIRM_WORKOUT_AI_PROPOSAL' "$HOST/scripts/smoke-pi-web.sh" || fail "smoke contains confirmation"
grep -Fq '[p]ython3.*pi_telegram_channel' "$TELEGRAM/check.sh" || fail "single poller assertion is missing"
[[ "$(yq -r '.spec.workloads[] | select(.name == "mimifit") | .ports.assistant' "$HOST/inventory.yaml")" == 8093 ]] || fail "assistant port is missing"
if rg -n '(sk-[A-Za-z0-9_-]{20,}|cpa_[A-Za-z0-9_-]{8,}|MIMIFIT_POCKETBASE_PASSWORD=)' "$PI_WEB" -g '!check.sh' >/dev/null; then
  fail "credential-like material found"
fi
printf 'anemone MimiFit Pi Web tests: steady-state stage, atomic apply, rollback, state and PID boundaries passed\n'
