#!/usr/bin/env bash
set -euo pipefail

service="${MIMIFIT_PI_WEB_SERVICE:-mimifit-pi-web.service}"
base="${MIMIFIT_PI_WEB_BASE:-/opt/mimifit-pi-web}"
health_url="${MIMIFIT_PI_WEB_HEALTH_URL:-http://127.0.0.1:8093/health}"
staged="$base/.staged-update"
rollback="$base/.update-rollback"

test -s "$rollback/current-release"
test -s "$staged/release"
staged_target="$(readlink -f "$staged")"
[[ "$staged_target" == "$base/.staged-updates/"* && -d "$staged_target" ]]
[[ "$(readlink -f "$base/current")" == "$(cat "$staged/release")" ]]
systemctl is-active --quiet "$service"
curl -fsS --max-time 2 "$health_url" | jq -e '.runtime == "pi" and .canonicalWritesAllowed == false' >/dev/null
[[ "$(systemctl show -p MainPID --value mimifit-pocketbase.service)" == "$(cat "$rollback/pocketbase-pid")" ]]
[[ "$(systemctl show -p MainPID --value pi-telegram-channel.service)" == "$(cat "$rollback/telegram-pid")" ]]
[[ "$(systemctl show -p MainPID --value caddy.service)" == "$(cat "$rollback/caddy-pid")" ]]

# These are the final commands: after public and local validation there must be
# no later failure that could request a rollback whose evidence was deleted.
rm -f "$staged"
rm -rf "$staged_target"
rm -rf "$rollback"
