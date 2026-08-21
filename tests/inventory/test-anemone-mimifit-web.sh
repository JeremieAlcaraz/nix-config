#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HOST="$ROOT/hosts/anemone"
SERVICE_DIR="$HOST/services/mimifit"

fail() { echo "anemone web test failed: $*" >&2; exit 1; }

for path in \
  "$HOST/scripts/apply-web.sh" \
  "$SERVICE_DIR/web-check.sh" \
  "$SERVICE_DIR/Caddyfile" \
  "$SERVICE_DIR/web-release.conf"; do
  [[ -f "$path" ]] || fail "missing ${path#"$ROOT"/}"
done

for path in \
  "$HOST/scripts/apply-web.sh" \
  "$SERVICE_DIR/web-check.sh"; do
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

plan="$(PATH="$fake_bin:$PATH" "$HOST/scripts/apply-web.sh" dry-run)"
grep -Fq '127.0.0.1:8092 only' <<<"$plan" || fail "dry-run omits loopback boundary"
grep -Fq 'PocketBase and the assistant are neither migrated nor' <<<"$plan" || fail "dry-run omits PocketBase/assistant isolation"
grep -Fq 'No SSH, download, package, service, Tailscale or secret mutation' <<<"$plan" || fail "dry-run mutation boundary is unclear"

summary="$(cd "$ROOT" && just --summary)"
for recipe in anemone-web-apply anemone-web-build anemone-web-check; do
  grep -qw "$recipe" <<<"$summary" || fail "missing just recipe $recipe"
done

[[ "$(yq -r '.spec.workloads[] | select(.name == "mimifit") | .ports.web' "$HOST/inventory.yaml")" == "8092" ]] || fail "web port missing from inventory"
grep -Fq 'web' "$HOST/scripts/provision.sh" || fail "web Proxmox tag is not declared"

# shellcheck disable=SC1091
source "$SERVICE_DIR/web-release.conf"
[[ "$MIMIFIT_WEB_SOURCE_REF" =~ ^[0-9a-f]{40}$ ]] || fail "source ref is not an exact commit"
[[ "$MIMIFIT_WEB_PORT" == "8092" ]] || fail "unexpected web port pin"
[[ "$MIMIFIT_WEB_POCKETBASE_URL" == "https://host.tailnet.example" ]] || fail "web build does not target the private PocketBase endpoint"
[[ "$MIMIFIT_WEB_ASSISTANT_URL" == "https://host.tailnet.example" ]] || fail "web build does not target the private assistant endpoint"
[[ "$MIMIFIT_WEB_ASSISTANT_BACKEND_PORT" == "8093" ]] || fail "web health gate does not target the Pi production backend"
[[ "$MIMIFIT_WEB_DEMO_MODE" == "false" ]] || fail "web build must not default to demo mode"

caddyfile="$SERVICE_DIR/Caddyfile"
grep -Fq 'bind 127.0.0.1' "$caddyfile" || fail "Caddyfile is not loopback-bound"
grep -Fq ':8092' "$caddyfile" || fail "Caddyfile does not declare the pinned web port"
grep -Fq 'root * /opt/mimifit-web/current/dist' "$caddyfile" || fail "Caddyfile does not serve the atomic release symlink"
grep -Fq 'try_files {path} /index.html' "$caddyfile" || fail "Caddyfile is missing SPA fallback routing"
! grep -Eq '0\.0\.0\.0|OPENAI_API_KEY|sk-[A-Za-z0-9_-]{20,}' "$caddyfile" || fail "Caddyfile exposes a listener or credential"

# shellcheck disable=SC2016 # Match the literal guarded command in the deploy script.
grep -Fq '"$COREPACK_BIN" pnpm install --frozen-lockfile' "$HOST/scripts/apply-web.sh" || fail "locked install is missing"
grep -Fq 'apps/web' "$HOST/scripts/apply-web.sh" || fail "web deploy does not archive the current workspace path"
grep -Fq 'pnpm --filter @mimifit/web build' "$HOST/scripts/apply-web.sh" || fail "web build step is missing"
grep -Fq "iname '*.env'" "$HOST/scripts/apply-web.sh" || fail "environment-file bundle rejection is missing"
grep -Fq 'credential-like material' "$HOST/scripts/apply-web.sh" || fail "credential scan gate is missing"
grep -Fq 'sk-proj-' "$HOST/scripts/apply-web.sh" || fail "credential scan gate does not match the proven web-ci.yml pattern"
grep -Fq 'previous web release restored' "$HOST/scripts/apply-web.sh" || fail "web rollback path is missing"
grep -Fq 'PocketBase and the assistant were not restarted' "$HOST/scripts/apply-web.sh" || fail "PocketBase/assistant failure boundary is missing"
grep -Fq 'refusing to build a production web release with demo mode enabled' "$HOST/scripts/apply-web.sh" || fail "demo-mode production guard is missing"

grep -Fq 'https://host.tailnet.example' "$SERVICE_DIR/assistant-release.conf" || fail "assistant allowed origins do not include the web endpoint"

if rg -n 'sk-[A-Za-z0-9][A-Za-z0-9_-]{19,}' "$HOST" \
  -g '!services/mimifit/secrets/mimifit.yaml' >/dev/null; then
  fail "credential-like material found in Anemone declaration"
fi

grep -Fq '/opt/mimifit-web/current' "$HOST/runbook.md" || fail "web rollback symlink is not documented"
grep -Fq 'svc:mimifit-web' "$HOST/runbook.md" || fail "web Tailscale service is not documented"

printf 'anemone web tests: release, build, loopback, rollback and dry-run boundaries passed\n'
