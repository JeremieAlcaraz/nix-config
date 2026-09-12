#!/usr/bin/env bash
set -euo pipefail

tailscale ssh root@aster 'bash -s' <<'REMOTE'
set -euo pipefail
# shellcheck disable=SC1091
source /etc/pi-worker/mimiremind.env
: "${MIMIREMIND_API_TOKEN:?missing MimiRemind token}"
[[ "${MIMIREMIND_SOURCE:-}" == pi-worker ]]
[[ "${MIMIREMIND_URL:-}" == https://host.tailnet.example ]]
key="infra-768-pi-worker-$(date -u +%Y%m%dT%H%M%SZ)-$$"
payload='{"at":"2099-01-01T00:00:00Z","text":"Infra #768 controlled Aster consumer certification","channels":["ntfy"],"source":"pi-worker"}'
created="$(curl --noproxy '*' -fsS --max-time 15 \
  -H "Authorization: Bearer $MIMIREMIND_API_TOKEN" \
  -H 'Content-Type: application/json' \
  -H "Idempotency-Key: $key" \
  -d "$payload" "$MIMIREMIND_URL/reminders")"
id="$(printf '%s' "$created" | python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])')"
[[ "$id" == rem_* ]]
[[ "$(printf '%s' "$created" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("source", ""))')" == pi-worker ]]
cancelled="$(curl --noproxy '*' -fsS --max-time 15 -X DELETE \
  -H "Authorization: Bearer $MIMIREMIND_API_TOKEN" \
  "$MIMIREMIND_URL/reminders/$id")"
[[ "$(printf '%s' "$cancelled" | python3 -c 'import json,sys; print(json.load(sys.stdin)["status"])')" == cancelled ]]
printf 'Aster MimiRemind create/cancel passed: %s (source=pi-worker)\n' "$id"
REMOTE
