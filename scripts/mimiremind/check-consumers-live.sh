#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

log() { printf '[mimiremind-consumers] %s\n' "$*"; }

log 'validating Aster curated runtime without modifying it'
just aster-sync-dry-run >/tmp/mimiremind-aster-sync-dry-run.log
grep -Fq 'MimiRemind extension present exactly once as consumer pi-worker' /tmp/mimiremind-aster-sync-dry-run.log
just aster-check

log 'validating Jasmine host, supervised runtime, relay and same-origin boundary'
just host-check jasmine

log 'checking stable service access from intended consumers'
just ts-service-smoke root@aster https://host.tailnet.example/health allow tailscale-ssh
just aster-mimiremind-smoke
just ts-service-smoke root@jasmine https://host.tailnet.example/health allow tailscale-ssh

log 'checking stable service denial from unintended consumers'
just ts-service-smoke root@anemone https://host.tailnet.example/health deny tailscale-ssh
just ts-service-smoke root@acacia https://host.tailnet.example/health deny tailscale-ssh

log 'all live MimiRemind consumer checks passed'
