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
dpkg-query -W -f='${db:Status-Status}' resolvconf | grep -qx installed
[[ -L /etc/resolv.conf ]]
[[ "$(readlink -f /etc/resolv.conf)" == /run/resolvconf/resolv.conf ]]
test -f /etc/.pve-ignore.resolv.conf
model_config=/var/lib/pi-telegram-channel/isolated/mimifit/agent/models.json
mapfile -t model_endpoint < <(python3 - "$model_config" <<'PY'
import json, sys
from urllib.parse import urlparse
base = json.load(open(sys.argv[1], encoding="utf-8"))["providers"]["clover"]["baseUrl"].rstrip("/")
parsed = urlparse(base)
if parsed.scheme != "https" or not parsed.hostname:
    raise SystemExit(1)
print(parsed.hostname)
print(base + "/models")
PY
)
[[ "${#model_endpoint[@]}" == 2 ]]
getent hosts "${model_endpoint[0]}" >/dev/null
getent hosts api.telegram.org >/dev/null
curl -sS -o /dev/null --connect-timeout 5 --max-time 10 "${model_endpoint[1]}"
grep -Fqx 'Wants=network-online.target mimifit-pocketbase.service' /etc/systemd/system/pi-telegram-channel.service
grep -Fqx 'StartLimitIntervalSec=30min' /etc/systemd/system/pi-telegram-channel.service
grep -Fqx 'StartLimitBurst=5' /etc/systemd/system/pi-telegram-channel.service
grep -Fqx 'RestartSec=30s' /etc/systemd/system/pi-telegram-channel.service
grep -Fqx 'RestartSteps=5' /etc/systemd/system/pi-telegram-channel.service
grep -Fqx 'RestartMaxDelaySec=5min' /etc/systemd/system/pi-telegram-channel.service
! grep -Fqx 'Requires=mimifit-pocketbase.service' /etc/systemd/system/pi-telegram-channel.service
pid1_rss_kib="$(awk '$1 == "VmRSS:" { print $2 }' /proc/1/status)"
[[ "$pid1_rss_kib" =~ ^[0-9]+$ ]]
(( pid1_rss_kib < 262144 ))
test -f /opt/mimifit-pi/current/.pi/extensions/mimifit/index.ts
test ! -e /opt/mimifit-pi/current/.pi/extensions/mimifit-assistant
health_json="$(/opt/pi-telegram-channel/current/bin/pi-telegram-healthcheck)"
jq -e '.status == "ok" and (.polling.consecutiveFailures | type == "number")' <<<"$health_json" >/dev/null
grep -Fqx 'PI_TELEGRAM_STALE_FAILURE_THRESHOLD=3' /etc/pi-telegram-channel/daemon.env
[[ "$(pgrep -fc '[p]ython3.*pi_telegram_channel')" == 1 ]]
[[ "$(pgrep -fc 'pi-telegram-channel.*isolated/cli.ts|src/isolated/cli.ts')" == 1 ]]
! journalctl -u "$service" --no-pager | grep -Eq '([0-9]{8,10}:[A-Za-z0-9_-]{20,}|sk-[A-Za-z0-9_-]{20,}|MIMIFIT_POCKETBASE_PASSWORD=)'
curl -fsS http://127.0.0.1:8090/api/health >/dev/null
systemctl is-active --quiet mimifit-pi-web.service
curl -fsS http://127.0.0.1:8093/health | jq -e '.runtime == "pi" and .canonicalWritesAllowed == false' >/dev/null
REMOTE
