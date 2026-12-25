#!/usr/bin/env bash
# shellcheck disable=SC2016 # Assertions intentionally match literal remote-shell variables.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SERVICE="$ROOT/hosts/bluebell/services/content"
HOST_SCRIPTS="$ROOT/hosts/bluebell/scripts"
TAILSCALE_SERVICES="$ROOT/ops/tailscale/services.json"
fail() { echo "FAIL: $*" >&2; exit 1; }

for file in \
  "$SERVICE/apply-runtime.sh" \
  "$SERVICE/bootstrap.sh" \
  "$SERVICE/check-prerequisites.sh" \
  "$SERVICE/check.sh" \
  "$SERVICE/smoke.sh" \
  "$SERVICE/readonly-smoke.sh" \
  "$SERVICE/git-workspace.sh" \
  "$SERVICE/.CONTENT_GIT_WORKSPACE" \
  "$SERVICE/content.conf" \
  "$SERVICE/content.service" \
  "$HOST_SCRIPTS/apply.sh" \
  "$HOST_SCRIPTS/content-workspace.sh" \
  "$HOST_SCRIPTS/runtime.sh"; do
  [[ -f "$file" ]] || fail "missing declaration: $file"
done

for script in "$SERVICE"/*.sh "$HOST_SCRIPTS/apply.sh" "$HOST_SCRIPTS/content-workspace.sh" "$HOST_SCRIPTS/runtime.sh"; do
  bash -n "$script"
done

for executable in \
  "$SERVICE/apply-runtime.sh" "$SERVICE/bootstrap.sh" "$SERVICE/check-prerequisites.sh" \
  "$SERVICE/check.sh" "$SERVICE/smoke.sh" "$SERVICE/readonly-smoke.sh" "$SERVICE/git-workspace.sh" \
  "$HOST_SCRIPTS/apply.sh" "$HOST_SCRIPTS/content-workspace.sh" "$HOST_SCRIPTS/runtime.sh"; do
  [[ -x "$executable" ]] || fail "script is not executable: $executable"
done

grep -Fq 'User=contentdev' "$SERVICE/content.service" || fail "systemd user is not isolated"
grep -Fq 'Restart=always' "$SERVICE/content.service" || fail "systemd restart is not permanent"
grep -Fq -- '--no-server' "$SERVICE/content.service" || fail "Process Compose control server is not disabled"
grep -Fq 'ProtectSystem=strict' "$SERVICE/content.service" || fail "systemd filesystem hardening missing"
grep -Fqx 'ReadOnlyPaths=/srv/j12zcontent/repo/content' "$SERVICE/content.service" || fail "legacy Mutagen content rollback is not read-only"
grep -Fqx 'ReadOnlyPaths=/var/lib/content/repo' "$SERVICE/content.service" || fail "durable Git workspace is writable before #763"
grep -Fqx 'BindPaths=/var/lib/content/runtime/kiwi-state:/var/lib/content/repo/content/.kiwi/state' "$SERVICE/content.service" || fail "rebuildable KiwiFS state is not isolated"
grep -Fqx 'BindPaths=/var/lib/content/runtime/server.lock:/var/lib/content/repo/content/.kiwi/server.lock' "$SERVICE/content.service" || fail "runtime lock is not isolated"
if grep -Eq '^ReadWritePaths=/var/lib/content(/repo)?$' "$SERVICE/content.service"; then
  fail "durable workspace has a broad write grant before #763"
fi
for condition in \
  'ConditionPathExists=/var/lib/content/.CONTENT_GIT_WORKSPACE' \
  'ConditionPathExists=/var/lib/content/repo/.git' \
  'ConditionPathIsDirectory=/var/lib/content/repo/content'; do
  grep -Fqx "$condition" "$SERVICE/content.service" || fail "missing workspace condition: $condition"
done
grep -Fq 'Requires=tailscaled.service' "$SERVICE/content.service" || fail "Tailscale dependency missing"

for expected in \
  'KIWIFS_CONTENT_ROOT=/var/lib/content/repo/content' \
  'KIWIFS_HOST=127.0.0.1' \
  'KIWIFS_PORT=3333' \
  'KIWIFS_VERSIONING=none' \
  'GOFLAGS=-p=1' \
  'NODE_OPTIONS=--max-old-space-size=768' \
  'KIWIFS_UI_HOST=127.0.0.1' \
  'KIWIFS_UI_PORT=5174' \
  'KIWIFS_UI_PROBE_HOST=127.0.0.1' \
  'KIWIFS_UI_ALLOWED_HOSTS=host.tailnet.example,host.tailnet.example' \
  'KIWIFS_OPEN_BROWSER=0'; do
  grep -Fqx "$expected" "$SERVICE/content.conf" || fail "missing runtime env: $expected"
done

if rg -n '0\.0\.0\.0|allowedHosts=true|StrictHostKeyChecking=no|cloudflare|funnel' \
  "$SERVICE/content.conf" "$SERVICE/content.service" >/dev/null; then
  fail "runtime weakens the Tailscale-only boundary"
fi
if rg -ni '(password|token|secret|api[_-]?key)=' "$SERVICE/content.conf" >/dev/null; then
  fail "runtime environment contains a secret-like assignment"
fi

for expected in 'git-workspace.sh" check' "grep -Fq '__TAILSCALE_IPV4__'" 'go mod download' 'go build -o ./tmp/kiwifs .' 'npm-lock.sha256' 'npm ci --no-audit --no-fund' "tar -C '\$UI/dist' -xzf '\$APP/ui-dist.tar.gz'" \
  'systemd-analyze verify' 'process-compose --no-server --dry-run' 'systemctl enable --now' 'http://127.0.0.1:5174/health'; do
  grep -Fq "$expected" "$SERVICE/apply-runtime.sh" || fail "apply contract missing: $expected"
done

grep -Fq 'services/content-sync/mimicontent-live-mirror.json" flush' "$HOST_SCRIPTS/apply.sh" || fail "apply does not flush Mutagen first"
grep -Fq 'never provisions the workspace or recreates Mutagen implicitly' "$HOST_SCRIPTS/apply.sh" || fail "runtime mutation boundaries are not explicit"
workspace_dry_run="$("$HOST_SCRIPTS/content-workspace.sh" dry-run)"
grep -Fq 'no bundle, SSH connection, Git workspace, service, Mutagen or remote mutation' <<<"$workspace_dry_run" || fail "workspace dry-run boundary missing"
grep -Fq 'refs/heads/main' "$HOST_SCRIPTS/content-workspace.sh" || fail "workspace bootstrap is not main-bound"
grep -Fq 'bundle create' "$HOST_SCRIPTS/content-workspace.sh" || fail "workspace bootstrap does not use committed Git objects"
grep -Fq 'services/content-sync/mimicontent-live-mirror.json" check' "$HOST_SCRIPTS/apply.sh" || fail "apply does not verify Mutagen"
grep -Fq 'dry-run|prerequisites|apply' "$HOST_SCRIPTS/apply.sh" || fail "reconstruction prerequisite mode missing"
grep -Fq '"$stage/check.sh" local' "$HOST_SCRIPTS/apply.sh" || fail "apply must validate loopback before the Tailscale service exists"
grep -Fq 'git-workspace.sh .CONTENT_GIT_WORKSPACE' "$HOST_SCRIPTS/runtime.sh" || fail "runtime checks omit Git workspace declarations"
if rg -n 'content/.content-readonly-smoke|live-mirror.json.*flush' "$HOST_SCRIPTS/runtime.sh" >/dev/null; then
  fail "read-only smoke still depends on Mutagen-propagated content"
fi
grep -Fq "git -C \"\$WORKSPACE\" ls-files 'content/**/*.md'" "$SERVICE/readonly-smoke.sh" || fail "read-only smoke does not use a tracked durable fixture"
grep -Fq 'git -C "$WORKSPACE" status --porcelain' "$SERVICE/readonly-smoke.sh" || fail "read-only smoke does not verify workspace cleanliness"

[[ "$(jq '[.services[] | select(.name == "content")] | length' "$TAILSCALE_SERVICES")" == "1" ]] || fail "content service declaration missing or duplicated"
[[ "$(jq -r '.services[] | select(.name == "content") | .host' "$TAILSCALE_SERVICES")" == "root@bluebell" ]] || fail "svc:content is not on Bluebell"
[[ "$(jq -r '.services[] | select(.name == "content") | .port' "$TAILSCALE_SERVICES")" == "5174" ]] || fail "canonical content port drift"
[[ "$(jq -r '.services[] | select(.name == "content") | .transport' "$TAILSCALE_SERVICES")" == "tailscale-ssh" ]] || fail "canonical content transport drift"
[[ "$(jq '[.services[] | select(.name == "dev-content")] | length' "$TAILSCALE_SERVICES")" == "0" ]] || fail "retired dev-content service remains active"
[[ "$(jq '[.removedServices[] | select(. == "dev-content")] | length' "$TAILSCALE_SERVICES")" == "1" ]] || fail "dev-content tombstone missing or duplicated"
grep -Fq 'svc:content' "$SERVICE/check.sh" || fail "canonical content service target missing"
grep -Fq 'http://127.0.0.1:5174' "$SERVICE/check.sh" || fail "canonical Bluebell proxy target missing"

grep -Fq 'tailscale-ssh) REMOTE_SHELL=(tailscale ssh)' "$ROOT/scripts/tailscale/ts-serve-on-host.sh" || fail "Tailscale SSH serve transport missing"
grep -Fq 'tailscale-ssh) REMOTE_SHELL=(tailscale ssh)' "$ROOT/scripts/tailscale/ts-service-drain-on-host.sh" || fail "Tailscale SSH drain transport missing"
grep -Fq 'tailscale serve get-config --all' "$SERVICE/check.sh" || fail "live service configuration check missing"
grep -Fq 'svc:content' "$SERVICE/check.sh" || fail "dev-content service identity check missing"
grep -Fq 'http://127.0.0.1:5174' "$SERVICE/check.sh" || fail "loopback proxy target check missing"
grep -Fq 'tailscale funnel status --json' "$SERVICE/check.sh" || fail "Funnel absence check missing"

dry_run="$("$HOST_SCRIPTS/apply.sh" dry-run)"
grep -Fq 'DRY RUN: no SSH connection' <<<"$dry_run" || fail "dry-run boundary missing"
grep -Fq 'systemd -> Process Compose -> Air + Vite' <<<"$dry_run" || fail "runtime plan incomplete"
grep -Fq 'https://host.tailnet.example' <<<"$dry_run" || fail "secure service URL missing from runtime plan"

if rg -n 'hosts/(acacia|azalea)|j12z-acacia|c/dotfiles|/srv/j12zdotcom' \
  "$SERVICE" "$HOST_SCRIPTS/apply.sh" "$HOST_SCRIPTS/runtime.sh" >/dev/null; then
  fail "content runtime crosses an excluded boundary"
fi

for recipe in status logs check smoke readonly restart test; do
  grep -Fq "content-runtime-$recipe" "$ROOT/justfile" || fail "missing just recipe: $recipe"
done
for recipe in plan check apply; do
  grep -Fq "content-workspace-$recipe" "$ROOT/justfile" || fail "missing workspace recipe: $recipe"
done
"$ROOT/tests/inventory/test-content-git-workspace.sh" >/dev/null

printf 'Bluebell content tests: split code/data roots, read-only cutover boundary, Git confinement, network and recovery contracts passed\n'
