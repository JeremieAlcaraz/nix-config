#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-dry-run}"; CONFIRMATION="${2:-}"; HOST="${PI_TELEGRAM_HOST:-anemone}"
CONFIRM="MIMIFIT-PI-TELEGRAM-CUTOVER"
case "$MODE" in
 dry-run) echo "DRY RUN: enable the staged Pi Telegram service on $HOST with the existing bot token; rollback stops/disables it before any legacy poller restoration."; exit 0;;
 apply|rollback) [[ "$CONFIRMATION" == "$CONFIRM" ]] || { echo "confirmation must be $CONFIRM" >&2; exit 2; };;
 *) echo "Usage: $0 [dry-run|apply|rollback] [confirmation]" >&2; exit 2;;
esac
if [[ "$MODE" == rollback ]]; then
  tailscale ssh "root@$HOST" 'set -euo pipefail
service=pi-telegram-channel.service
rollback=/var/lib/pi-telegram-channel/rollback-pre-unified
systemctl disable --now "$service"
test ! -S /run/pi-telegram-channel/daemon.sock
[[ "$(pgrep -fc '\''[p]ython3.*pi_telegram_channel'\'' || true)" == 0 ]]
test -f "$rollback/READY"
package_release="$(cat "$rollback/package-release")"
product_release="$(cat "$rollback/product-release")"
[[ "$package_release" == /opt/pi-telegram-channel/releases/* && -d "$package_release" ]]
[[ "$product_release" == /opt/mimifit-pi/releases/* && -d "$product_release" ]]
ln -sfn "$package_release" /opt/pi-telegram-channel/current.rollback
mv -Tf /opt/pi-telegram-channel/current.rollback /opt/pi-telegram-channel/current
ln -sfn "$product_release" /opt/mimifit-pi/current.rollback
mv -Tf /opt/mimifit-pi/current.rollback /opt/mimifit-pi/current
install -m 0640 -o root -g pi-telegram-channel "$rollback/daemon.env" /etc/pi-telegram-channel/daemon.env
install -m 0640 -o root -g pi-telegram-channel "$rollback/isolated-runtimes.json" /etc/pi-telegram-channel/isolated-runtimes.json
install -m 0644 "$rollback/pi-telegram-channel.service" /etc/systemd/system/pi-telegram-channel.service
systemctl daemon-reload
! systemctl is-active --quiet "$service"
echo "previous Telegram runtime artifacts restored; poller remains stopped and disabled"
'
  exit 0
fi
tailscale ssh "root@$HOST" 'set -euo pipefail
test -s /etc/pi-telegram-channel/telegram-token
test -s /etc/pi-telegram-channel/mimifit.env
test -s /var/lib/pi-telegram-channel/isolated/mimifit/agent/auth.json
test -f /opt/mimifit-pi/current/.pi/extensions/mimifit/index.ts
test ! -e /opt/mimifit-pi/current/.pi/extensions/mimifit-assistant
[[ "$(pgrep -fc '\''[p]ython3.*pi_telegram_channel'\'' || true)" == 0 ]]
test ! -S /run/pi-telegram-channel/daemon.sock
pb_pid="$(systemctl show -p MainPID --value mimifit-pocketbase.service)"
web_pid="$(systemctl show -p MainPID --value mimifit-pi-web.service)"
web_state="$(systemctl is-active mimifit-pi-web.service || true)"
if ! systemctl enable --now pi-telegram-channel.service; then
  journalctl -u pi-telegram-channel.service -n 60 --no-pager >&2 || true
  systemctl disable --now pi-telegram-channel.service
  exit 1
fi
healthy=0
for _ in $(seq 1 80); do
  health_json="$(/opt/pi-telegram-channel/current/bin/pi-telegram-healthcheck 2>/dev/null || true)"
  if jq -e ".status == \"ok\" and (.polling.consecutiveFailures | type == \"number\")" <<<"$health_json" >/dev/null 2>&1 \
    && systemctl is-active --quiet pi-telegram-channel.service; then
    healthy=1
    break
  fi
  sleep .5
done
if [[ "$healthy" != 1 ]]; then
  journalctl -u pi-telegram-channel.service -n 60 --no-pager >&2 || true
  systemctl disable --now pi-telegram-channel.service
  exit 1
fi
[[ "$(pgrep -fc '\''[p]ython3.*pi_telegram_channel'\'')" == 1 ]]
[[ "$(systemctl show -p MainPID --value mimifit-pocketbase.service)" == "$pb_pid" ]]
[[ "$(systemctl show -p MainPID --value mimifit-pi-web.service)" == "$web_pid" ]]
[[ "$(systemctl is-active mimifit-pi-web.service || true)" == "$web_state" ]]
'
echo "Pi Telegram production poller enabled; exactly one poller is active and legacy pollers must remain stopped."
