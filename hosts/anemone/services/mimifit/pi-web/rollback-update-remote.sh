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
rollback="$base/.update-rollback"

test -s "$rollback/current-release"
old="$(cat "$rollback/current-release")"
[[ "$old" == "$base/releases/"* && -d "$old" ]]
for evidence in pocketbase-pid telegram-pid caddy-pid runtime.env "$service" models.json settings.json; do
  test -s "$rollback/$evidence"
done

systemctl stop "$service"
ln -sfn "$old" "$base/current.rollback"
mv -Tf "$base/current.rollback" "$base/current"
install -m 0640 -o root -g mimifit-pi-web "$rollback/runtime.env" "$etc_dir/runtime.env"
install -m 0644 "$rollback/$service" "$unit_dir/$service"
install -m 0600 -o mimifit-pi-web -g mimifit-pi-web "$rollback/models.json" "$agent_dir/models.json"
install -m 0600 -o mimifit-pi-web -g mimifit-pi-web "$rollback/settings.json" "$agent_dir/settings.json"
systemctl daemon-reload
systemctl start "$service"
healthy=0
for _ in $(seq 1 "$health_attempts"); do
  if curl -fsS --max-time 2 "$health_url" | jq -e '.runtime == "pi" and .canonicalWritesAllowed == false' >/dev/null 2>&1; then healthy=1; break; fi
  sleep "$health_delay"
done
[[ "$healthy" == 1 ]] || { echo "Restored Pi Web release failed local health validation" >&2; exit 1; }
[[ "$(systemctl show -p MainPID --value mimifit-pocketbase.service)" == "$(cat "$rollback/pocketbase-pid")" ]]
[[ "$(systemctl show -p MainPID --value pi-telegram-channel.service)" == "$(cat "$rollback/telegram-pid")" ]]
[[ "$(systemctl show -p MainPID --value caddy.service)" == "$(cat "$rollback/caddy-pid")" ]]

# Recovery evidence is removed only after the restored service and boundaries pass.
rm -rf "$rollback"
printf 'Previous Pi Web release restored and verified.\n'
