#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "$ROOT/hosts/anemone/services/pi-telegram-channel/release.conf"
HOST="${PI_TELEGRAM_HOST:-anemone}"

"$ROOT/hosts/anemone/scripts/remote-readonly.sh" "$HOST" <<'REMOTE'
set -euo pipefail
service=pi-telegram-channel.service
systemctl is-active --quiet "$service"
[[ "$(systemctl show -p User --value "$service")" == pi-telegram-channel ]]
[[ "$(systemctl show -p MainPID --value "$service")" =~ ^[1-9][0-9]*$ ]]
[[ "$(stat -c '%U:%G:%a' /var/lib/pi-telegram-channel)" == pi-telegram-channel:pi-telegram-channel:700 ]]
[[ "$(stat -c '%U:%G:%a' /run/pi-telegram-channel)" == pi-telegram-channel:pi-telegram-channel:700 ]]
[[ "$(stat -c '%U:%G:%a' /etc/pi-telegram-channel/telegram-token)" == root:root:600 ]]
[[ "$(stat -c '%U:%G:%a' /etc/pi-telegram-channel/mimifit.env)" == root:pi-telegram-channel:640 ]]
[[ "$(stat -c '%U:%G:%a' /var/lib/pi-telegram-channel/isolated/mimifit/agent/auth.json)" == pi-telegram-channel:pi-telegram-channel:600 ]]
grep -Fqx 'Wants=network-online.target mimifit-pocketbase.service' /etc/systemd/system/pi-telegram-channel.service
! grep -Fqx 'Requires=mimifit-pocketbase.service' /etc/systemd/system/pi-telegram-channel.service
test -f /opt/mimifit-pi/current/.pi/extensions/mimifit/index.ts
test ! -e /opt/mimifit-pi/current/.pi/extensions/mimifit-assistant
/opt/pi-telegram-channel/current/bin/pi-telegram-healthcheck | grep -q '"status": "ok"'
[[ "$(pgrep -fc '[p]ython3.*pi_telegram_channel')" == 1 ]]
[[ "$(pgrep -fc 'pi-telegram-channel.*isolated/cli.ts|src/isolated/cli.ts')" == 1 ]]
! journalctl -u "$service" --no-pager | grep -Eq '([0-9]{8,10}:[A-Za-z0-9_-]{20,}|sk-[A-Za-z0-9_-]{20,}|MIMIFIT_POCKETBASE_PASSWORD=)'
curl -fsS http://127.0.0.1:8090/api/health >/dev/null
systemctl is-active --quiet mimifit-pi-web.service
curl -fsS http://127.0.0.1:8093/health | jq -e '.runtime == "pi" and .canonicalWritesAllowed == false' >/dev/null
REMOTE
