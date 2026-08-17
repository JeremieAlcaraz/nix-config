#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SERVICE="$ROOT/hosts/bluebell/services/content-dev"
HOST_SCRIPTS="$ROOT/hosts/bluebell/scripts"
fail() { echo "FAIL: $*" >&2; exit 1; }

for file in \
  "$SERVICE/apply-runtime.sh" \
  "$SERVICE/bootstrap.sh" \
  "$SERVICE/check-prerequisites.sh" \
  "$SERVICE/check.sh" \
  "$SERVICE/smoke.sh" \
  "$SERVICE/content-dev.conf" \
  "$SERVICE/content-dev.service" \
  "$HOST_SCRIPTS/apply.sh" \
  "$HOST_SCRIPTS/runtime.sh"; do
  [[ -f "$file" ]] || fail "missing declaration: $file"
done

for script in "$SERVICE"/*.sh "$HOST_SCRIPTS/apply.sh" "$HOST_SCRIPTS/runtime.sh"; do
  bash -n "$script"
done

for executable in \
  "$SERVICE/apply-runtime.sh" "$SERVICE/bootstrap.sh" "$SERVICE/check-prerequisites.sh" \
  "$SERVICE/check.sh" "$SERVICE/smoke.sh" "$HOST_SCRIPTS/apply.sh" "$HOST_SCRIPTS/runtime.sh"; do
  [[ -x "$executable" ]] || fail "script is not executable: $executable"
done

grep -Fq 'User=contentdev' "$SERVICE/content-dev.service" || fail "systemd user is not isolated"
grep -Fq 'Restart=always' "$SERVICE/content-dev.service" || fail "systemd restart is not permanent"
grep -Fq -- '--no-server' "$SERVICE/content-dev.service" || fail "Process Compose control server is not disabled"
grep -Fq 'ProtectSystem=strict' "$SERVICE/content-dev.service" || fail "systemd filesystem hardening missing"
grep -Fq 'Requires=tailscaled.service' "$SERVICE/content-dev.service" || fail "Tailscale dependency missing"

for expected in \
  'KIWIFS_CONTENT_ROOT=../../content' \
  'KIWIFS_HOST=127.0.0.1' \
  'KIWIFS_PORT=3333' \
  'KIWIFS_VERSIONING=none' \
  'GOFLAGS=-p=1' \
  'NODE_OPTIONS=--max-old-space-size=768' \
  'KIWIFS_UI_HOST=__TAILSCALE_IPV4__' \
  'KIWIFS_UI_PORT=5174' \
  'KIWIFS_UI_PROBE_HOST=__TAILSCALE_IPV4__' \
  'KIWIFS_UI_ALLOWED_HOSTS=host.tailnet.example' \
  'KIWIFS_OPEN_BROWSER=0'; do
  grep -Fqx "$expected" "$SERVICE/content-dev.conf" || fail "missing runtime env: $expected"
done

if rg -n '0\.0\.0\.0|allowedHosts=true|StrictHostKeyChecking=no|cloudflare|funnel' \
  "$SERVICE/content-dev.conf" "$SERVICE/content-dev.service" >/dev/null; then
  fail "runtime weakens the Tailscale-only boundary"
fi
if rg -ni '(password|token|secret|api[_-]?key)=' "$SERVICE/content-dev.conf" >/dev/null; then
  fail "runtime environment contains a secret-like assignment"
fi

for expected in 'tailscale ip -4' "s/__TAILSCALE_IPV4__/\$tailscale_ip/g" 'go mod download' 'go build -o ./tmp/kiwifs .' 'npm-lock.sha256' 'npm ci --no-audit --no-fund' "tar -C '\$UI/dist' -xzf '\$APP/ui-dist.tar.gz'" \
  'systemd-analyze verify' 'process-compose --no-server --dry-run' 'systemctl enable --now'; do
  grep -Fq "$expected" "$SERVICE/apply-runtime.sh" || fail "apply contract missing: $expected"
done

grep -Fq 'content-dev-sync.sh" flush' "$HOST_SCRIPTS/apply.sh" || fail "apply does not flush Mutagen first"
grep -Fq 'content-dev-sync.sh" check' "$HOST_SCRIPTS/apply.sh" || fail "apply does not verify Mutagen"
grep -Fq 'dry-run|prerequisites|apply' "$HOST_SCRIPTS/apply.sh" || fail "reconstruction prerequisite mode missing"

dry_run="$("$HOST_SCRIPTS/apply.sh" dry-run)"
grep -Fq 'DRY RUN: no SSH connection' <<<"$dry_run" || fail "dry-run boundary missing"
grep -Fq 'systemd -> Process Compose -> Air + Vite' <<<"$dry_run" || fail "runtime plan incomplete"

if rg -n 'hosts/(acacia|azalea)|j12z-acacia|c/dotfiles|/srv/j12zdotcom' \
  "$SERVICE" "$HOST_SCRIPTS/apply.sh" "$HOST_SCRIPTS/runtime.sh" >/dev/null; then
  fail "content-dev runtime crosses an excluded boundary"
fi

for recipe in status logs check smoke restart test; do
  grep -Fq "content-dev-runtime-$recipe" "$ROOT/justfile" || fail "missing just recipe: $recipe"
done

printf 'Bluebell content-dev tests: systemd, cache, network, recovery and dry-run contracts passed\n'
