#!/usr/bin/env bash
set -eEuo pipefail
MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
CONFIRM="MIMIFIT-PI-WEB-PRODUCTION"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
HOST="${MIMIFIT_HOST:-anemone}"
PUBLIC_URL="${MIMIFIT_ASSISTANT_TAILSCALE_URL:-https://host.tailnet.example}"
PI_PORT=8093
LEGACY_PORT=8091

case "$MODE" in
  dry-run)
    cat <<EOF
DRY RUN: publish the validated Pi Web runtime behind $PUBLIC_URL.
- precheck Pi on 127.0.0.1:$PI_PORT and legacy rollback on 127.0.0.1:$LEGACY_PORT
- update only svc:mimifit-assistant to target port $PI_PORT
- verify public Pi health
- stop/disable legacy only after public success
- preserve its immutable release, unit and root-only environment for rollback
EOF
    exit 0
    ;;
  apply|rollback)
    [[ "$CONFIRMATION" == "$CONFIRM" ]] || { echo "confirmation must be $CONFIRM" >&2; exit 2; }
    ;;
  *) echo "Usage: $0 [dry-run|apply|rollback] [confirmation]" >&2; exit 2 ;;
esac

route() {
  "$ROOT/scripts/tailscale/ts-serve-on-host.sh" "root@$HOST" mimifit-assistant "$1" http ssh
}

restore_legacy() {
  tailscale ssh "root@$HOST" 'set -euo pipefail
systemctl enable --now mimifit-assistant.service
for _ in $(seq 1 40); do
  if curl -fsS --max-time 2 http://127.0.0.1:8091/health | jq -e '\''.status == "ok" and .mode == "openai" and .canonicalWritesAllowed == false'\'' >/dev/null 2>&1; then exit 0; fi
  sleep .5
done
exit 1'
  route "$LEGACY_PORT"
  curl -fsS --max-time 20 "$PUBLIC_URL/health" | jq -e '.status == "ok" and .mode == "openai" and .canonicalWritesAllowed == false' >/dev/null
}

if [[ "$MODE" == rollback ]]; then
  restore_legacy
  echo "Pi Web production rollback completed: public traffic targets the preserved legacy runtime; Pi remains isolated."
  exit 0
fi

state="$(tailscale ssh "root@$HOST" 'set -euo pipefail
systemctl is-active --quiet mimifit-pocketbase.service
systemctl is-active --quiet mimifit-assistant.service
systemctl is-active --quiet mimifit-pi-web-canary.service
systemctl is-active --quiet pi-telegram-channel.service
curl -fsS http://127.0.0.1:8091/health | jq -e '\''.status == "ok" and .mode == "openai" and .canonicalWritesAllowed == false'\'' >/dev/null
curl -fsS http://127.0.0.1:8093/health | jq -e '\''.status == "ok" and .runtime == "pi" and .canonicalWritesAllowed == false'\'' >/dev/null
printf "%s %s %s\n" "$(systemctl show -p MainPID --value mimifit-pocketbase.service)" "$(systemctl show -p MainPID --value caddy.service)" "$(systemctl show -p MainPID --value pi-telegram-channel.service)"')"
read -r pb_pid web_pid telegram_pid <<<"$state"
[[ "$pb_pid" =~ ^[1-9][0-9]*$ && "$web_pid" =~ ^[1-9][0-9]*$ && "$telegram_pid" =~ ^[1-9][0-9]*$ ]]

rollback_armed=1
rollback_on_error() {
  status=$?
  if [[ "$rollback_armed" == 1 ]]; then
    echo "Pi Web cutover failed; restoring the preserved legacy route." >&2
    restore_legacy || true
  fi
  exit "$status"
}
trap rollback_on_error ERR

"$ROOT/scripts/tailscale/ts-service-add.py" mimifit-assistant "root@$HOST" "$PI_PORT" --tag tag:newmachine
curl -fsS --max-time 20 "$PUBLIC_URL/health" | jq -e '.status == "ok" and .runtime == "pi" and .canonicalWritesAllowed == false' >/dev/null

tailscale ssh "root@$HOST" "set -euo pipefail
systemctl disable --now mimifit-assistant.service
! systemctl is-active --quiet mimifit-assistant.service
[[ \"\$(systemctl is-enabled mimifit-assistant.service || true)\" == disabled ]]
[[ \"\$(systemctl show -p MainPID --value mimifit-pocketbase.service)\" == '$pb_pid' ]]
[[ \"\$(systemctl show -p MainPID --value caddy.service)\" == '$web_pid' ]]
[[ \"\$(systemctl show -p MainPID --value pi-telegram-channel.service)\" == '$telegram_pid' ]]
"

"$ROOT/hosts/anemone/services/mimifit/pi-web-canary/check.sh"
rollback_armed=0
trap - ERR
echo "Pi Web production cutover completed: public traffic targets the isolated Pi runtime and the preserved legacy runtime is stopped."
