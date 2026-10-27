#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SERVICES="$ROOT/ops/tailscale/services.json"
RUNBOOK="$ROOT/hosts/calendula/runbook.md"
DRAIN="$ROOT/scripts/tailscale/ts-service-drain-on-host.sh"
SMOKE="$ROOT/scripts/tailscale/ts-service-smoke-from-host.sh"

fail() { echo "MimiRemind Tailscale service test failed: $*" >&2; exit 1; }

[[ "$(jq '[.services[] | select(.name == "mimiremind")] | length' "$SERVICES")" == "1" ]] || fail "service declaration missing or duplicated"
[[ "$(jq -r '.services[] | select(.name == "mimiremind") | .host' "$SERVICES")" == "root@calendula" ]] || fail "wrong service host"
[[ "$(jq -r '.services[] | select(.name == "mimiremind") | .port' "$SERVICES")" == "8787" ]] || fail "wrong backend port"
[[ "$(jq -r '.services[] | select(.name == "mimiremind") | .autoApproveTag' "$SERVICES")" == "tag:newmachine" ]] || fail "wrong auto-approval boundary"
[[ "$(jq -r '.services[] | select(.name == "mimiremind") | .transport' "$SERVICES")" == "tailscale-ssh" ]] || fail "wrong remote transport"

expected_sources='["192.0.2.20","192.0.2.20","192.0.2.20","192.0.2.20","192.0.2.20"]'
actual_sources="$(jq -c '.services[] | select(.name == "mimiremind") | .accessSources | sort' "$SERVICES")"
[[ "$actual_sources" == "$expected_sources" ]] || fail "least-privilege source list does not match Marigold, Jasmine, Aster and Heather"
[[ "$(jq -r '.services[] | select(.name == "mimiremind") | .accessSources[]' "$SERVICES" | sort -u | wc -l | tr -d ' ')" == "5" ]] || fail "source identities must be unique"
! jq -e '.services[] | select(.name == "mimiremind") | .accessSources[] | select(. == "autogroup:members" or . == "tag:newmachine" or . == "*")' "$SERVICES" >/dev/null || fail "broad source selector is forbidden"

[[ -x "$DRAIN" ]] || fail "targeted drain helper is not executable"
[[ -x "$SMOKE" ]] || fail "remote access smoke helper is not executable"
bash -n "$SMOKE"
grep -Fq 'EXPECTATION="${3:-allow}"' "$SMOKE" || fail "smoke expectation boundary missing"
grep -Fq "curl --noproxy '*' -fsS --max-time 12" "$SMOKE" || fail "bounded direct remote HTTP check missing"
! grep -Fq 'tailscale serve reset' "$DRAIN" || fail "global Serve reset is forbidden"
grep -Fq 'just ts-service-add mimiremind root@calendula 8787 tag:newmachine http tailscale-ssh' "$RUNBOOK" || fail "golden-path publication command missing"
grep -Fq 'http://host.tailnet.example:8787' "$RUNBOOK" || fail "direct fallback is not documented"
grep -Fq 'just ts-service-drain mimiremind root@calendula dry-run tailscale-ssh' "$RUNBOOK" || fail "targeted rollback preview missing"

echo "MimiRemind Tailscale service declaration tests passed"
