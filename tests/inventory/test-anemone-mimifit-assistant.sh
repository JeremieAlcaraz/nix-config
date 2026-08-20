#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HOST="$ROOT/hosts/anemone"
SERVICE_DIR="$HOST/services/mimifit"

fail() { echo "anemone assistant test failed: $*" >&2; exit 1; }

for path in \
  "$HOST/scripts/apply-assistant.sh" \
  "$HOST/scripts/sync-assistant-secrets.sh" \
  "$HOST/scripts/diagnose-assistant.sh" \
  "$SERVICE_DIR/assistant-check.sh" \
  "$SERVICE_DIR/assistant-preflight.sh" \
  "$SERVICE_DIR/mimifit-assistant.service" \
  "$SERVICE_DIR/assistant-release.conf"; do
  [[ -f "$path" ]] || fail "missing ${path#"$ROOT"/}"
done

for path in \
  "$HOST/scripts/apply-assistant.sh" \
  "$HOST/scripts/sync-assistant-secrets.sh" \
  "$HOST/scripts/diagnose-assistant.sh" \
  "$SERVICE_DIR/assistant-check.sh" \
  "$SERVICE_DIR/assistant-preflight.sh"; do
  [[ -x "$path" ]] || fail "script is not executable: ${path#"$ROOT"/}"
  bash -n "$path"
done

fake_bin="$(mktemp -d)"
trap 'rm -rf "$fake_bin"' EXIT
for command in ssh tailscale; do
  cat >"$fake_bin/$command" <<'EOF'
#!/usr/bin/env bash
echo "remote command executed during dry-run: $0 $*" >&2
exit 97
EOF
  chmod +x "$fake_bin/$command"
done

plan="$(PATH="$fake_bin:$PATH" "$HOST/scripts/apply-assistant.sh" dry-run)"
grep -Fq '127.0.0.1:8091 only' <<<"$plan" || fail "dry-run omits loopback boundary"
grep -Fq 'PocketBase is neither migrated nor restarted' <<<"$plan" || fail "dry-run omits PocketBase isolation"
grep -Fq 'No SSH, download, package, service, Tailscale, secret or data mutation' <<<"$plan" || fail "dry-run mutation boundary is unclear"
secret_plan="$(PATH="$fake_bin:$PATH" "$HOST/scripts/sync-assistant-secrets.sh" dry-run)"
grep -Fq 'root:root 0600' <<<"$secret_plan" || fail "secret plan omits runtime permissions"
grep -Fq 'Neither mode prints the key' <<<"$secret_plan" || fail "secret plan omits redaction contract"

summary="$(cd "$ROOT" && just --summary)"
for recipe in anemone-assistant-secrets anemone-assistant-apply anemone-assistant-build anemone-assistant-check anemone-assistant-diagnose; do
  grep -qw "$recipe" <<<"$summary" || fail "missing just recipe $recipe"
done

[[ "$(yq -r '.spec.workloads[] | select(.name == "mimifit") | .ports.assistant' "$HOST/inventory.yaml")" == "8091" ]] || fail "assistant port missing from inventory"
grep -Fq 'assistant' "$HOST/scripts/provision.sh" || fail "assistant Proxmox tag is not declared"

# shellcheck disable=SC1091
source "$SERVICE_DIR/assistant-release.conf"
[[ "$MIMIFIT_ASSISTANT_SOURCE_REF" =~ ^[0-9a-f]{40}$ ]] || fail "source ref is not an exact commit"
[[ "$MIMIFIT_ASSISTANT_NODE_VERSION" == "24.14.0" ]] || fail "unexpected Node.js version"
[[ "$MIMIFIT_ASSISTANT_NODE_SHA256" =~ ^[0-9a-f]{64}$ ]] || fail "Node.js checksum is not pinned"
[[ "$MIMIFIT_ASSISTANT_PNPM_VERSION" == "11.18.0" ]] || fail "pnpm version is not pinned"
[[ "$MIMIFIT_ASSISTANT_POCKETBASE_URL" == "http://127.0.0.1:8090" ]] || fail "assistant does not use local PocketBase"

service="$SERVICE_DIR/mimifit-assistant.service"
grep -Fqx 'Wants=network-online.target mimifit-pocketbase.service' "$service" || fail "assistant must request PocketBase without being stopped alongside it"
! grep -Fqx 'Requires=mimifit-pocketbase.service' "$service" || fail "assistant must survive the PocketBase backup stop/start cycle"
for value in \
  'User=mimifit-assistant' \
  'Group=mimifit-assistant' \
  'EnvironmentFile=/etc/mimifit-assistant/assistant.env' \
  'ExecStartPre=/opt/mimifit-assistant/current/assistant-preflight.sh' \
  'NoNewPrivileges=true' \
  'ProtectSystem=strict' \
  'ProtectHome=true' \
  'PrivateTmp=true' \
  'CapabilityBoundingSet='; do
  grep -Fqx "$value" "$service" || fail "service hardening missing: $value"
done
! grep -Eq '0\.0\.0\.0|OPENAI_API_KEY|sk-[A-Za-z0-9_-]{20,}' "$service" || fail "service file exposes a listener or credential"

env \
  MIMIFIT_ASSISTANT_MODE=openai \
  MIMIFIT_ASSISTANT_PORT=8091 \
  MIMIFIT_POCKETBASE_URL=http://127.0.0.1:8090 \
  OPENAI_MODEL=gpt-4.1-mini \
  OPENAI_API_KEY="sk-$(printf 'a%.0s' {1..24})" \
  "$SERVICE_DIR/assistant-preflight.sh"
if env \
  MIMIFIT_ASSISTANT_MODE=openai \
  MIMIFIT_ASSISTANT_PORT=8091 \
  MIMIFIT_POCKETBASE_URL=http://127.0.0.1:8090 \
  OPENAI_MODEL=gpt-4.1-mini \
  OPENAI_API_KEY=invalid \
  "$SERVICE_DIR/assistant-preflight.sh" >/dev/null 2>&1; then
  fail "invalid provider credential passed the service preflight"
fi

# shellcheck disable=SC2016 # Match the literal guarded command in the deploy script.
grep -Fq '"$COREPACK_BIN" pnpm install --frozen-lockfile' "$HOST/scripts/apply-assistant.sh" || fail "locked install is missing"
grep -Fq -- '--prod deploy --legacy' "$HOST/scripts/apply-assistant.sh" || fail "production deploy step is missing"
grep -Fq "name '.env'" "$HOST/scripts/apply-assistant.sh" || fail "environment-file bundle rejection is missing"
grep -Fq 'Node.js archive checksum mismatch' "$HOST/scripts/apply-assistant.sh" || fail "Node.js checksum gate is missing"
grep -Fq 'previous assistant release restored' "$HOST/scripts/apply-assistant.sh" || fail "assistant rollback path is missing"
grep -Fq 'PocketBase was not restarted' "$HOST/scripts/apply-assistant.sh" || fail "PocketBase failure boundary is missing"

if rg -n 'sk-[A-Za-z0-9][A-Za-z0-9_-]{19,}' "$HOST" \
  -g '!services/mimifit/secrets/mimifit.yaml' >/dev/null; then
  fail "credential-like material found in Anemone declaration"
fi

grep -Fq 'stateless Chat Completions' "$SERVICE_DIR/README.md" || fail "provider retention boundary is not documented"
grep -Fq '30 days' "$SERVICE_DIR/README.md" || fail "provider abuse-monitoring retention is not documented"
grep -Fq '/opt/mimifit-assistant/current' "$HOST/runbook.md" || fail "assistant rollback symlink is not documented"
grep -Fq 'svc:mimifit-assistant' "$HOST/runbook.md" || fail "assistant Tailscale service is not documented"

printf 'anemone assistant tests: release, secret, loopback, rollback and dry-run boundaries passed\n'
