#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
service=$(jq -e '.services[] | select(.name == "mimirelation")' "$ROOT/ops/tailscale/services.json")
[[ "$(jq -r .host <<<"$service")" = root@jasmine ]]
[[ "$(jq -r .port <<<"$service")" = 5173 ]]
[[ "$(jq -r .transport <<<"$service")" = tailscale-ssh ]]
[[ "$(jq -r .autoApproveTag <<<"$service")" = tag:newmachine ]]
grep -Fq 'https://host.tailnet.example/' "$ROOT/hosts/jasmine/README.md"
grep -Fq 'Ne jamais utiliser' "$ROOT/hosts/jasmine/runbook.md"
grep -Fq 'http://127.0.0.1:5173/' "$ROOT/hosts/jasmine/services/mimirelation/check-runtime.sh"
if grep -R -E 'funnel.*mimirelation|mimirelation.*funnel' "$ROOT/ops/tailscale" >/dev/null; then
  echo 'MimiRelation must not be declared through Funnel' >&2
  exit 1
fi
echo 'MimiRelation private publication contract tests passed'
