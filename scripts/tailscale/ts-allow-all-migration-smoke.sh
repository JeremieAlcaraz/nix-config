#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

log() { printf '[tailscale-allow-all-smoke] %s\n' "$*"; }

[[ "$(hostname -s)" == "marigold" ]] || {
  echo 'ERROR: run the tailnet migration smoke from marigold' >&2
  exit 1
}

log 'checking Marigold administrative SSH to Calendula'
tailscale ssh root@calendula true

log 'checking Git SSH to Gitea from Marigold'
git ls-remote origin HEAD >/dev/null

log 'checking MimiRemind access from declared consumers'
curl --noproxy '*' -fsS --max-time 12 https://host.tailnet.example/health >/dev/null
just ts-service-smoke root@aster https://host.tailnet.example/health allow tailscale-ssh
just ts-service-smoke root@jasmine https://host.tailnet.example/health allow tailscale-ssh

log 'checking MimiRemind denial from undeclared tagged hosts'
just ts-service-smoke root@anemone https://host.tailnet.example/health deny tailscale-ssh
just ts-service-smoke root@acacia https://host.tailnet.example/health deny tailscale-ssh

log 'checking a preserved non-restricted service from Anemone'
just ts-service-smoke root@anemone https://host.tailnet.example/api/healthz allow tailscale-ssh

log 'post-migration allow/deny matrix passed'
