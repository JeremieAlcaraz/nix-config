#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
HOST="${PI_TELEGRAM_HOST:-anemone}"
CONFIRM="MIMIFIT-PI-TELEGRAM-DELETE-OLD-BUNDLES"
case "$MODE" in
  dry-run)
    echo "DRY RUN: keep only the active Pi-only Telegram package/product releases and delete rollback-pre-unified on $HOST. The active service, state and credentials are preserved."
    exit 0
    ;;
  apply)
    [[ "$CONFIRMATION" == "$CONFIRM" ]] || { echo "confirmation must be $CONFIRM" >&2; exit 2; }
    ;;
  *) echo "Usage: $0 [dry-run|apply] [confirmation]" >&2; exit 2 ;;
esac

tailscale ssh "root@$HOST" 'set -euo pipefail
current_product="$(readlink -f /opt/mimifit-pi/current)"
current_package="$(readlink -f /opt/pi-telegram-channel/current)"
[[ "$current_product" == /opt/mimifit-pi/releases/* && -d "$current_product" ]]
[[ "$current_package" == /opt/pi-telegram-channel/releases/* && -d "$current_package" ]]
systemctl is-active --quiet pi-telegram-channel.service
[[ "$(pgrep -fc '\''[p]ython3.*pi_telegram_channel'\'')" == 1 ]]
for path in /opt/mimifit-pi/releases/*; do [[ "$path" == "$current_product" ]] || rm -rf -- "$path"; done
for path in /opt/pi-telegram-channel/releases/*; do [[ "$path" == "$current_package" ]] || rm -rf -- "$path"; done
rm -rf /var/lib/pi-telegram-channel/rollback-pre-unified
[[ "$(find /opt/mimifit-pi/releases -mindepth 1 -maxdepth 1 -type d | wc -l)" == 1 ]]
[[ "$(find /opt/pi-telegram-channel/releases -mindepth 1 -maxdepth 1 -type d | wc -l)" == 1 ]]
test ! -d /var/lib/pi-telegram-channel/rollback-pre-unified
systemctl is-active --quiet pi-telegram-channel.service
[[ "$(pgrep -fc '\''[p]ython3.*pi_telegram_channel'\'')" == 1 ]]
echo "old Telegram product/package releases and rollback bundle deleted"
'
