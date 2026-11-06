#!/usr/bin/env bash
# shellcheck disable=SC1091,SC2016 # Fixture sources pins and matches literal shell contracts.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HOST="$ROOT/hosts/buttercup"
SERVICE="$HOST/services/mimibook"
fail() { echo "mimibook-live test failed: $*" >&2; exit 1; }

for file in \
  "$SERVICE/runtime-versions.conf" "$SERVICE/npmrc.public" "$SERVICE/install-runtime.sh" \
  "$SERVICE/deploy-live.sh" "$SERVICE/mimibook.service" \
  "$SERVICE/check.sh" "$SERVICE/smoke.sh" "$SERVICE/converge-cache.sh" "$SERVICE/repair-cache.sh" "$SERVICE/check-package-managers.py" \
  "$HOST/scripts/apply.sh" "$HOST/scripts/check.sh" "$HOST/scripts/smoke.sh"; do
  [[ -f "$file" ]] || fail "missing runtime contract: $file"
done
[[ ! -e "$SERVICE/release.conf" ]] || fail "immutable release contract remains"
[[ ! -e "$SERVICE/process-compose.yml" ]] || fail "product Process Compose profile is duplicated in Infra"

for script in "$SERVICE"/*.sh "$HOST/scripts"/*.sh; do bash -n "$script"; done
fixture="$(mktemp -d)"
trap 'rm -rf "$fixture"' EXIT
git -C "$fixture" init -q
git -C "$fixture" -c user.name=Fixture -c user.email=fixture@example.invalid commit --allow-empty -qm fixture
plan="$(MIMIBOOK_LOCAL_SOURCE_ROOT="$fixture" "$HOST/scripts/apply.sh" dry-run)"
grep -Fq 'systemd -> Process Compose -> Hono watch + two Vite HMR + proxy' <<<"$plan" || fail "dry-run plan misses supervisor topology"
grep -Fq 'source ref:' <<<"$plan" || fail "dry-run does not declare the canonical commit"
grep -Fq 'No Git clone' <<<"$plan" || fail "dry-run does not declare source authority"
grep -Fq 'DRY RUN: no SSH' <<<"$plan" || fail "dry-run safety boundary missing"

source "$SERVICE/runtime-versions.conf"
[[ "$NODE_VERSION" == 22.23.4 && "$PNPM_VERSION" == 11.20.0 ]] || fail "Node/pnpm pins drifted"
[[ "$PROCESS_COMPOSE_VERSION" == 1.116.0 ]] || fail "Process Compose pin drifted"
[[ "$JUST_VERSION" == 1.46.0 ]] || fail "just pin drifted"
[[ "$TYPST_VERSION" == 0.13.1 ]] || fail "Typst pin drifted"
[[ "$PANDOC_VERSION" == 3.7.0.2 && "$POPPLER_VERSION" == 22.12.0 ]] || fail "PDF tool pins drifted"
for checksum in NODE_LINUX_X64_SHA256 PROCESS_COMPOSE_LINUX_AMD64_SHA256 JUST_LINUX_AMD64_SHA256 PANDOC_LINUX_AMD64_SHA256 TYPST_LINUX_X64_SHA256; do
  [[ "${!checksum}" =~ ^[0-9a-f]{64}$ ]] || fail "invalid checksum: $checksum"
done

grep -Fq 'MARKER="$SOURCE_ROOT/.MIMIBOOK_MUTAGEN_MIRROR"' "$SERVICE/install-runtime.sh" || fail "marker prerequisite missing"
grep -Fq "root:mimibook:444" "$SERVICE/install-runtime.sh" || fail "marker ownership guard missing"
grep -Fq 'bash "$ROOT/converge-cache.sh"' "$SERVICE/install-runtime.sh" || fail "cache ownership convergence missing"
grep -Fq '"$NODE_ROOT/bin/corepack" prepare' "$SERVICE/install-runtime.sh" || fail "unprivileged Corepack preparation missing"
if grep -Eq '^corepack prepare' "$SERVICE/install-runtime.sh"; then fail "Corepack cache must not be prepared as root"; fi
grep -Fq 'runuser -u mimibook -- env' "$SERVICE/check.sh" || fail "runtime pnpm check must use service identity"
grep -Fq 'package-manager cache ownership drift' "$SERVICE/check.sh" || fail "cache ownership check missing"
if rg -n '(^|[[:space:]=])npm_config_store_dir=' "$SERVICE" >/dev/null; then fail "pnpm 11 ignores npm_config_store_dir"; fi
grep -Fq 'install -d -o root -g mimibook-workspaces -m 0750 /etc/mimibook' "$HOST/scripts/configure-mimibook-clover.sh" || fail "Clover setup must preserve workspace controller config access"
python3 - "$SERVICE/check-package-managers.py" "$fixture/pins" <<'PY'
import json
import subprocess
import sys
from pathlib import Path
checker, directory = sys.argv[1:]
root = Path(directory)
paths = ['package.json', 'packages/book-project/package.json', 'apps/book-cover/package.json', 'apps/book-pdf-review/chat/package.json', 'apps/book-pdf-review/webapp/package.json']
for name in paths:
    path = root / name
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps({'packageManager': 'pnpm@11.20.0'}))
assert subprocess.run([sys.executable, checker, directory, '11.20.0'], capture_output=True).returncode == 0
(root / paths[3]).write_text(json.dumps({'packageManager': 'pnpm@11.5.0'}))
result = subprocess.run([sys.executable, checker, directory, '11.20.0'], capture_output=True, text=True)
assert result.returncode != 0 and paths[3] in result.stderr
PY
grep -Fq 'pnpm install --frozen-lockfile' "$SERVICE/install-runtime.sh" || fail "locked dependency install missing"
grep -Fq 'compile --book-root "$book_root" --output-root build' "$SERVICE/install-runtime.sh" || fail "fresh-mirror book compilation missing"
grep -Fq 'NPM_CONFIG_USERCONFIG="$ROOT/npmrc.public"' "$SERVICE/install-runtime.sh" || fail "public package routing is not isolated"
grep -Fq 'ln -sfn "$NODE_ROOT/bin/$tool" "/usr/local/bin/$tool"' "$SERVICE/install-runtime.sh" || fail "login-shell Node/pnpm exposure missing"
grep -Fq '@jeremie:registry=http://host.tailnet.example:3000/' "$SERVICE/npmrc.public" || fail "public scoped registry drift"
if rg -ni '(_auth|authToken|password|token=)' "$SERVICE/npmrc.public" >/dev/null; then fail "credentials found in public npm routing"; fi
if rg -n 'git (clone|checkout|fetch)|/opt/daisy-apps/mimibook/app' "$SERVICE" "$HOST/scripts" \
    --glob '!workspaces/**' --glob '!check-workspaces.sh' >/dev/null; then
  fail "runtime mirror still contains artifact/checkout deployment"
fi
[[ -d "$SERVICE/workspaces" ]] || fail "isolated proposal workspace declaration missing"
grep -Fq '/srv/mimibook/repo' "$SERVICE/workspaces/config.json" && fail "proposal workspace overlaps the runtime mirror"

for expected in \
  'WorkingDirectory=/srv/mimibook/repo' \
  'EnvironmentFile=/opt/infra/mimibook/source.env' \
  'PDF_REVIEW_CHAT_ENABLED=true' \
  'MIMIBOOK_RUNTIME_REPO_ROOT=/srv/mimibook/repo' \
  'PDF_REVIEW_PI_AGENT_DIR=/var/lib/mimibook/pi-agent' \
  'NPM_CONFIG_USERCONFIG=/opt/infra/mimibook/npmrc.public' \
  'pnpm_config_store_dir=/var/cache/mimibook/pnpm-store' \
  'process-compose.mimibook.yaml' \
  'MIMIBOOK_PORT=8765' 'MIMIBOOK_BACKEND_PORT=8766' \
  'MIMIBOOK_REVIEW_PORT=5173' 'MIMIBOOK_COVER_PORT=5174' \
  'ReadWritePaths=/srv/mimibook/repo /srv/mimibook/workspaces /var/cache/mimibook /var/lib/mimibook' \
  'ProtectSystem=strict' 'NoNewPrivileges=true'; do
  grep -Fq "$expected" "$SERVICE/mimibook.service" || fail "systemd contract missing: $expected"
done

for route in '/__health' '/review/' '/cover/' '/__cover-context' '/__chat-capabilities' '/__review/inputs?pageCount=1' '/__review/proposals'; do
  grep -Fq "$route" "$SERVICE/check.sh" || fail "health route missing: $route"
done
for port in 8765 8766 5173 5174; do
  grep -Fq "$port" "$SERVICE/check.sh" || fail "listener check missing: $port"
done
for runtime in docker podman nerdctl; do grep -Fq "$runtime" "$SERVICE/check.sh" || fail "container-runtime absence check missing: $runtime"; done
grep -Fq 'apps/book-pdf-review/scripts/rebuild_pdf.py' "$SERVICE/smoke.sh" || fail "PDF rebuild smoke missing"
grep -Fq 'COREPACK_HOME=/var/cache/mimibook/corepack' "$SERVICE/smoke.sh" || fail "PDF rebuild lacks pinned pnpm runtime"
grep -Fq '/__build-status' "$SERVICE/smoke.sh" || fail "PDF rebuild status route check missing"
grep -Fq 'Process Compose did not recover the backend' "$SERVICE/smoke.sh" || fail "child recovery smoke missing"
grep -Fq 'systemd did not recover Process Compose' "$SERVICE/smoke.sh" || fail "systemd recovery smoke missing"

[[ "$(yq -r '.spec.resources.cores' "$HOST/inventory.yaml")" == 4 ]] || fail "CPU drift"
[[ "$(yq -r '.spec.resources.memory_mb' "$HOST/inventory.yaml")" == 4096 ]] || fail "RAM drift"
[[ "$(yq -r '.spec.resources.swap_mb' "$HOST/inventory.yaml")" == 2048 ]] || fail "swap drift"
[[ "$(yq -r '.spec.resources.disk_gb' "$HOST/inventory.yaml")" == 32 ]] || fail "disk drift"
for recipe in mimibook-runtime-smoke mimibook-runtime-test; do rg -q "^${recipe}:" "$ROOT/justfile" || fail "missing recipe: $recipe"; done

printf 'mimibook-live tests: mirror authority, pinned runtime, systemd topology, loopback routes, recovery and dry-run passed\n'
