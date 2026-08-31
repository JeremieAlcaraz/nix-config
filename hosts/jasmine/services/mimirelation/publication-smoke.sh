#!/usr/bin/env bash
set -euo pipefail

host=host.tailnet.example
base="https://$host"

tailscale ping --c 1 "$host" >/dev/null
curl -fsS --max-time 12 "$base/" >/dev/null
curl -fsS --max-time 12 "$base/api/health" | jq -e '.code == 200' >/dev/null
curl -fsS --max-time 12 "$base/api/collections/people/records?perPage=1&fields=id" | jq -e '.totalItems > 0' >/dev/null

printf 'MimiRelation private same-origin publication smoke passed\n'
