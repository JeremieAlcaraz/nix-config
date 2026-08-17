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
  tailscale ssh "root@$HOST" 'set -euo pipefail; systemctl disable --now pi-telegram-channel.service; test ! -S /run/pi-telegram-channel/daemon.sock; echo "new production poller stopped and disabled"'
  exit 0
fi
tailscale ssh "root@$HOST" 'set -euo pipefail; test -s /etc/pi-telegram-channel/telegram-token; test -s /etc/pi-telegram-channel/mimifit.env; test -s /var/lib/pi-telegram-channel/isolated/mimifit/agent/auth.json; systemctl enable --now pi-telegram-channel.service; for i in $(seq 1 80); do /opt/pi-telegram-channel/current/bin/pi-telegram-healthcheck >/dev/null 2>&1 && systemctl is-active --quiet pi-telegram-channel.service && exit 0; sleep .5; done; journalctl -u pi-telegram-channel.service -n 60 --no-pager >&2; systemctl disable --now pi-telegram-channel.service; exit 1'
echo "Pi Telegram production poller enabled; legacy poller must remain stopped."
