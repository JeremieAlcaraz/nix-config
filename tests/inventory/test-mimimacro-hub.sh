#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SERVICE="$ROOT/hosts/heather/services/mimimacro"
fail(){ echo "mimimacro hub test failed: $*" >&2; exit 1; }

required=(README.md runtime.env mimimacro.service apply-runtime.sh check-runtime.sh deploy-poc.sh install-token.sh publish-private.sh check-publication.sh)
for file in "${required[@]}"; do [[ -f "$SERVICE/$file" ]] || fail "missing $file"; done
for file in apply-runtime.sh check-runtime.sh deploy-poc.sh install-token.sh publish-private.sh check-publication.sh; do
  [[ -x "$SERVICE/$file" ]] || fail "not executable: $file"
  bash -n "$SERVICE/$file"
done

grep -Fq 'User=mimimacro' "$SERVICE/mimimacro.service" || fail 'dedicated user missing'
grep -Fq 'LoadCredential=api-token:/etc/mimimacro/api-token' "$SERVICE/mimimacro.service" || fail 'systemd credential missing'
grep -Fq 'ReadWritePaths=/var/lib/mimimacro' "$SERVICE/mimimacro.service" || fail 'state boundary missing'
grep -Fxq 'MM_API_HOST=127.0.0.1' "$SERVICE/runtime.env" || fail 'loopback API missing'
grep -Fxq 'MM_PUBLIC_URL=https://host.tailnet.example' "$SERVICE/runtime.env" || fail 'public URL missing'
grep -Fxq 'MM_MIMIHOME_URL=https://host.tailnet.example' "$SERVICE/runtime.env" || fail 'MimiHome destination missing'
grep -Fq 'MIMIMACRO_ALLOWED_CALLBACKS=https://host.tailnet.example/v1/destinations/mimihome/callback' "$ROOT/hosts/heather/services/mimihome/runtime.env.template" || fail 'MimiHome callback allowlist missing'
! rg -n 'browser_worker.*enabled|ai_proposal.*enabled|MM_LLM_|MM_REPAIR_' "$SERVICE/runtime.env" "$SERVICE/mimimacro.service" >/dev/null || fail 'advanced executors enabled in POC'

fake=$(mktemp -d)
trap 'rm -rf "$fake"' EXIT
printf '#!/bin/sh\necho unexpected remote mutation >&2\nexit 99\n' >"$fake/tailscale"
chmod +x "$fake/tailscale"
PATH="$fake:$PATH" "$SERVICE/deploy-poc.sh" dry-run >/dev/null
PATH="$fake:$PATH" "$SERVICE/install-token.sh" dry-run >/dev/null
PATH="$fake:$PATH" "$SERVICE/publish-private.sh" dry-run >/dev/null

python3 - "$ROOT/ops/tailscale/services.json" <<'PY'
import json, sys
with open(sys.argv[1], encoding='utf-8') as handle:
    services=json.load(handle)['services']
assert [s for s in services if s['name']=='mimimacro'] == [{'name':'mimimacro','host':'root@heather','port':7331,'autoApproveTag':'tag:newmachine','transport':'tailscale-ssh'}]
PY
[[ "$(yq -r '.spec.workloads[] | select(.name == "mimimacro-poc") | .runtime' "$ROOT/hosts/heather/inventory.yaml")" == native-systemd ]] || fail 'inventory runtime drift'
[[ "$(yq -r '.spec.workloads[] | select(.name == "mimimacro-poc") | .ports.api' "$ROOT/hosts/heather/inventory.yaml")" == 7331 ]] || fail 'inventory port drift'

for recipe in token runtime runtime-check publication publication-check infra-test; do
  rg -q "^mimimacro-${recipe}" "$ROOT/justfile" || fail "missing just recipe: mimimacro-$recipe"
done
printf 'mimimacro hub tests: isolated runtime, secret boundary, dry-runs, inventory and Tailscale declaration passed\n'
