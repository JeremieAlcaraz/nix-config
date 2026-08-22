#!/usr/bin/env bash
set -euo pipefail

service="${MIMIFIT_PI_WEB_SERVICE:-mimifit-pi-web.service}"
base="${MIMIFIT_PI_WEB_BASE:-/opt/mimifit-pi-web}"
etc_dir="${MIMIFIT_PI_WEB_ETC_DIR:-/etc/mimifit-pi-web}"
unit_dir="${MIMIFIT_PI_WEB_UNIT_DIR:-/etc/systemd/system}"
agent_dir="${MIMIFIT_PI_WEB_AGENT_DIR:-/var/lib/mimifit-pi-web/agent}"
health_url="${MIMIFIT_PI_WEB_HEALTH_URL:-http://127.0.0.1:8093/health}"
health_attempts="${MIMIFIT_PI_WEB_HEALTH_ATTEMPTS:-80}"
health_delay="${MIMIFIT_PI_WEB_HEALTH_DELAY:-.25}"
expected_rid="${EXPECTED_RID:?EXPECTED_RID is required}"
staged="$base/.staged-update"
rollback="$base/.update-rollback"

test -s "$staged/release"
target="$(cat "$staged/release")"
[[ "$target" == "$base/releases/$expected_rid" && -d "$target" ]]
[[ -f "$target/product/apps/assistants/pi-web/dist/src/server.js" ]]
[[ -f "$target/product/.pi/extensions/mimifit/index.ts" ]]
current="$(readlink -f "$base/current")"
[[ "$current" == "$base/releases/"* && -d "$current" ]]
systemctl is-active --quiet "$service"
pb_pid="$(systemctl show -p MainPID --value mimifit-pocketbase.service)"
telegram_pid="$(systemctl show -p MainPID --value pi-telegram-channel.service)"
web_pid="$(systemctl show -p MainPID --value caddy.service)"
[[ "$pb_pid" =~ ^[1-9][0-9]*$ && "$telegram_pid" =~ ^[1-9][0-9]*$ && "$web_pid" =~ ^[1-9][0-9]*$ ]]

# mkdir is intentionally exclusive: stale recovery evidence must never be overwritten.
install -d -o root -g root -m 0755 "$base"
if ! mkdir -m 0700 "$rollback"; then
  echo "refusing Pi Web apply: an update rollback is already armed" >&2
  exit 75
fi
printf '%s\n' "$current" >"$rollback/current-release"
printf '%s\n' "$pb_pid" >"$rollback/pocketbase-pid"
printf '%s\n' "$telegram_pid" >"$rollback/telegram-pid"
printf '%s\n' "$web_pid" >"$rollback/caddy-pid"
install -m 0600 "$etc_dir/runtime.env" "$rollback/runtime.env"
install -m 0600 "$unit_dir/$service" "$rollback/$service"
install -m 0600 "$agent_dir/models.json" "$rollback/models.json"
install -m 0600 "$agent_dir/settings.json" "$rollback/settings.json"

systemctl stop "$service"
ln -sfn "$target" "$base/current.new"
mv -Tf "$base/current.new" "$base/current"
install -m 0640 -o root -g mimifit-pi-web "$staged/runtime.env" "$etc_dir/runtime.env"
install -m 0644 "$staged/$service" "$unit_dir/$service"
install -m 0600 -o mimifit-pi-web -g mimifit-pi-web "$staged/models.json" "$agent_dir/models.json"
install -m 0600 -o mimifit-pi-web -g mimifit-pi-web "$staged/settings.json" "$agent_dir/settings.json"
systemctl daemon-reload
systemd-analyze verify "$unit_dir/$service"
systemctl start "$service"
healthy=0
for _ in $(seq 1 "$health_attempts"); do
  if curl -fsS --max-time 2 "$health_url" | jq -e '.runtime == "pi" and .canonicalWritesAllowed == false' >/dev/null 2>&1; then healthy=1; break; fi
  sleep "$health_delay"
done
[[ "$healthy" == 1 ]] || { echo "Pi Web candidate failed local health validation" >&2; exit 1; }
[[ "$(systemctl show -p MainPID --value mimifit-pocketbase.service)" == "$pb_pid" ]]
[[ "$(systemctl show -p MainPID --value pi-telegram-channel.service)" == "$telegram_pid" ]]
[[ "$(systemctl show -p MainPID --value caddy.service)" == "$web_pid" ]]
printf 'Pi Web candidate is locally healthy; rollback remains armed pending public validation.\n'
