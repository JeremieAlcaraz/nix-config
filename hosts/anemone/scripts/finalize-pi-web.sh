#!/usr/bin/env bash
set -eEuo pipefail
MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
CONFIRM="MIMIFIT-PI-WEB-FINALIZE-AND-DELETE-LEGACY"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
HOST="${MIMIFIT_HOST:-anemone}"
PUBLIC_URL="${MIMIFIT_ASSISTANT_TAILSCALE_URL:-https://host.tailnet.example}"

case "$MODE" in
  dry-run)
    cat <<EOF
DRY RUN: replace the promoted canary process with mimifit-pi-web.service, resync Web Pi session state, validate the unchanged public route, then permanently delete the old canary and legacy OpenAI host artifacts. PocketBase, Web static assets and Telegram are not restarted.
EOF
    exit 0
    ;;
  apply)
    [[ "$CONFIRMATION" == "$CONFIRM" ]] || { echo "confirmation must be $CONFIRM" >&2; exit 2; }
    ;;
  *) echo "Usage: $0 [dry-run|apply] [confirmation]" >&2; exit 2 ;;
esac

state="$(tailscale ssh "root@$HOST" 'set -euo pipefail
systemctl is-active --quiet mimifit-pi-web-canary.service
! systemctl is-active --quiet mimifit-pi-web.service
systemctl is-active --quiet mimifit-pocketbase.service
systemctl is-active --quiet pi-telegram-channel.service
printf "%s %s %s\n" "$(systemctl show -p MainPID --value mimifit-pocketbase.service)" "$(systemctl show -p MainPID --value caddy.service)" "$(systemctl show -p MainPID --value pi-telegram-channel.service)"')"
read -r pb_pid web_pid telegram_pid <<<"$state"
[[ "$pb_pid" =~ ^[1-9][0-9]*$ && "$web_pid" =~ ^[1-9][0-9]*$ && "$telegram_pid" =~ ^[1-9][0-9]*$ ]]

rollback_armed=1
rollback() {
  status=$?
  if [[ "$rollback_armed" == 1 ]]; then
    echo "final Pi Web service failed; restoring the promoted canary process" >&2
    tailscale ssh "root@$HOST" 'systemctl disable --now mimifit-pi-web.service >/dev/null 2>&1 || true; systemctl enable --now mimifit-pi-web-canary.service' || true
  fi
  exit "$status"
}
trap rollback ERR

tailscale ssh "root@$HOST" "set -euo pipefail
systemctl stop mimifit-pi-web-canary.service
rm -rf /var/lib/mimifit-pi-web/agent
install -d -o mimifit-pi-web -g mimifit-pi-web -m 0700 /var/lib/mimifit-pi-web/agent
cp -a /var/lib/mimifit-pi-web-canary/agent/. /var/lib/mimifit-pi-web/agent/
python3 - <<'PY'
from pathlib import Path
path = Path('/var/lib/mimifit-pi-web/agent/models.json')
text = path.read_text().replace('mimifit-pi-web-canary.service', 'mimifit-pi-web.service')
path.write_text(text)
PY
chown -R mimifit-pi-web:mimifit-pi-web /var/lib/mimifit-pi-web
find /var/lib/mimifit-pi-web/agent -type d -exec chmod 0700 {} +
chmod 0600 /var/lib/mimifit-pi-web/agent/models.json /var/lib/mimifit-pi-web/agent/settings.json
systemctl enable --now mimifit-pi-web.service
healthy=0
for _ in \$(seq 1 80); do
  if curl -fsS --max-time 2 http://127.0.0.1:8093/health | jq -e '.runtime == \"pi\" and .canonicalWritesAllowed == false' >/dev/null 2>&1; then healthy=1; break; fi
  sleep .25
done
[[ \"\$healthy\" == 1 ]]
[[ \"\$(systemctl show -p MainPID --value mimifit-pocketbase.service)\" == '$pb_pid' ]]
[[ \"\$(systemctl show -p MainPID --value caddy.service)\" == '$web_pid' ]]
[[ \"\$(systemctl show -p MainPID --value pi-telegram-channel.service)\" == '$telegram_pid' ]]
"

curl -fsS --max-time 20 "$PUBLIC_URL/health" | jq -e '.status == "ok" and .runtime == "pi" and .canonicalWritesAllowed == false' >/dev/null

# Irreversible cleanup begins only after local and public final-service health.
rollback_armed=0
trap - ERR
tailscale ssh "root@$HOST" 'set -euo pipefail
systemctl disable --now mimifit-pi-web-canary.service mimifit-assistant.service >/dev/null 2>&1 || true
rm -f /etc/systemd/system/mimifit-pi-web-canary.service /etc/systemd/system/mimifit-assistant.service
systemctl daemon-reload
systemctl reset-failed mimifit-pi-web-canary.service mimifit-assistant.service >/dev/null 2>&1 || true
rm -rf /opt/mimifit-pi-web-canary /etc/mimifit-pi-web-canary /var/lib/mimifit-pi-web-canary /run/mimifit-pi-web-canary
rm -rf /opt/mimifit-assistant /etc/mimifit-assistant /var/lib/mimifit-assistant /run/mimifit-assistant
id mimifit-pi-web-canary >/dev/null 2>&1 && userdel mimifit-pi-web-canary || true
id mimifit-assistant >/dev/null 2>&1 && userdel mimifit-assistant || true
systemctl is-active --quiet mimifit-pi-web.service
test ! -e /opt/mimifit-pi-web-canary
test ! -e /opt/mimifit-assistant
'

"$ROOT/hosts/anemone/services/mimifit/pi-web/check.sh"
echo "Final Pi Web service is active; promoted-canary and legacy OpenAI host artifacts were deleted."
