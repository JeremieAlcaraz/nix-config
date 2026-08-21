#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
HOST="${MIMIFIT_PI_WEB_HOST:-anemone}"
CONFIRM="MIMIFIT-PI-WEB-CANARY"

case "$MODE" in
  dry-run)
    cat <<EOF
DRY RUN: control the isolated MimiFit Pi Web canary on $HOST.
  apply: enable/start only mimifit-pi-web-canary.service, verify Pi health,
         restart that canary once, and prove PocketBase/legacy/Telegram unchanged.
  rollback: stop/disable only the canary and verify custom-ai-sdk remains healthy.
  confirmation required: $CONFIRM
No service, route, secret, session or data mutation was performed.
EOF
    exit 0
    ;;
  apply|rollback)
    [[ "$CONFIRMATION" == "$CONFIRM" ]] || { echo "confirmation must be $CONFIRM" >&2; exit 2; }
    ;;
  *) echo "Usage: $0 [dry-run|apply|rollback] [confirmation]" >&2; exit 2 ;;
esac

if [[ "$MODE" == rollback ]]; then
  tailscale ssh "root@$HOST" 'set -euo pipefail
service=mimifit-pi-web-canary.service
systemctl disable --now "$service"
! systemctl is-active --quiet "$service"
[[ "$(systemctl show -p MainPID --value "$service")" == 0 ]]
curl -fsS http://127.0.0.1:8090/api/health >/dev/null
curl -fsS http://127.0.0.1:8091/health | jq -e '\''.status == "ok" and .mode == "openai" and .providerConfigured == true and .canonicalWritesAllowed == false'\'' >/dev/null
! ss -ltn | grep -q '\'':8093 '\''
echo "Pi Web canary stopped; custom-ai-sdk rollback remains healthy"
'
  exit 0
fi

tailscale ssh "root@$HOST" 'set -euo pipefail
service=mimifit-pi-web-canary.service
[[ -L /opt/mimifit-pi-web-canary/current ]]
[[ -s /etc/pi-telegram-channel/clover-api-key ]]
pb_pid="$(systemctl show -p MainPID --value mimifit-pocketbase.service)"
legacy_pid="$(systemctl show -p MainPID --value mimifit-assistant.service)"
telegram_state="$(systemctl is-active pi-telegram-channel.service || true)"
[[ "$pb_pid" =~ ^[1-9][0-9]*$ && "$legacy_pid" =~ ^[1-9][0-9]*$ ]]
systemctl enable --now "$service"
for _ in $(seq 1 80); do
  if curl -fsS --max-time 2 http://127.0.0.1:8093/health | jq -e '\''.runtime == "pi" and .canonicalWritesAllowed == false'\'' >/dev/null 2>&1; then break; fi
  sleep .5
done
curl -fsS http://127.0.0.1:8093/health | jq -e '\''.runtime == "pi"'\'' >/dev/null
first_pid="$(systemctl show -p MainPID --value "$service")"
[[ "$first_pid" =~ ^[1-9][0-9]*$ ]]
systemctl restart "$service"
for _ in $(seq 1 80); do
  next_pid="$(systemctl show -p MainPID --value "$service")"
  if [[ "$next_pid" =~ ^[1-9][0-9]*$ && "$next_pid" != "$first_pid" ]] && curl -fsS --max-time 2 http://127.0.0.1:8093/health >/dev/null 2>&1; then break; fi
  sleep .5
done
[[ "$(systemctl show -p MainPID --value "$service")" != "$first_pid" ]]
[[ "$(systemctl show -p MainPID --value mimifit-pocketbase.service)" == "$pb_pid" ]]
[[ "$(systemctl show -p MainPID --value mimifit-assistant.service)" == "$legacy_pid" ]]
[[ "$(systemctl is-active pi-telegram-channel.service || true)" == "$telegram_state" ]]
curl -fsS http://127.0.0.1:8090/api/health >/dev/null
curl -fsS http://127.0.0.1:8091/health >/dev/null
echo "Pi Web canary started and restart-tested; production PIDs unchanged"
'
