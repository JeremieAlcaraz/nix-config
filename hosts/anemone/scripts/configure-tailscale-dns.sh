#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
HOST="${MIMIFIT_TAILSCALE_TARGET:-anemone}"
CONFIRM="ANEMONE-TAILSCALE-DNS-CONVERGE"
CLOVER_HOST="${MIMIFIT_CLOVER_HOST:host.tailnet.example}"
PUBLIC_HOST="${MIMIFIT_PUBLIC_DNS_PROBE:-api.telegram.org}"
STATE_DIR="/var/lib/anemone-tailscale-dns"

case "$MODE" in
  dry-run)
    cat <<EOF
DRY RUN: converge Tailscale MagicDNS ownership on $HOST.
  resolver: install Debian resolvconf for ifupdown/dhclient integration
  private probe: $CLOVER_HOST
  public probe:  $PUBLIC_HOST
  safety: preserve resolver backup and PocketBase/Pi Web/Caddy/Telegram PIDs
  restart: local tailscaled only, through a detached transient systemd unit
No package, resolver, network or service mutation was performed.
EOF
    exit 0
    ;;
  apply)
    [[ "$CONFIRMATION" == "$CONFIRM" ]] || { echo "confirmation must be $CONFIRM" >&2; exit 2; }
    ;;
  *)
    echo "Usage: $0 [dry-run|apply] [confirmation]" >&2
    exit 2
    ;;
esac

before="$(tailscale ssh "root@$HOST" 'set -euo pipefail
jq -nc \
  --arg pocketbase "$(systemctl show -p MainPID --value mimifit-pocketbase.service)" \
  --arg piweb "$(systemctl show -p MainPID --value mimifit-pi-web.service)" \
  --arg caddy "$(systemctl show -p MainPID --value caddy.service)" \
  --arg telegram "$(systemctl show -p MainPID --value pi-telegram-channel.service)" \
  --arg pollers "$(pgrep -fc '"'"'[p]ython3.*pi_telegram_channel'"'"')" \
  '"'"'{pocketbase:$pocketbase,piweb:$piweb,caddy:$caddy,telegram:$telegram,pollers:$pollers}'"'"'
')"
for field in pocketbase piweb caddy telegram; do
  [[ "$(jq -r ".$field" <<<"$before")" =~ ^[1-9][0-9]*$ ]] || { echo "invalid $field PID boundary" >&2; exit 1; }
done
[[ "$(jq -r .pollers <<<"$before")" == 1 ]] || { echo "expected exactly one Telegram poller" >&2; exit 1; }

pocketbase_pid="$(jq -r .pocketbase <<<"$before")"
piweb_pid="$(jq -r .piweb <<<"$before")"
caddy_pid="$(jq -r .caddy <<<"$before")"
telegram_pid="$(jq -r .telegram <<<"$before")"

set +e
tailscale ssh "root@$HOST" "STATE_DIR=$(printf '%q' "$STATE_DIR") CLOVER_HOST=$(printf '%q' "$CLOVER_HOST") PUBLIC_HOST=$(printf '%q' "$PUBLIC_HOST") bash -s" <<'REMOTE'
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
install -d -o root -g root -m 0700 "$STATE_DIR"
if [[ ! -e "$STATE_DIR/resolv.conf.before" ]]; then
  cp -a /etc/resolv.conf "$STATE_DIR/resolv.conf.before"
  stat -c '%F %a %U:%G %N' /etc/resolv.conf >"$STATE_DIR/resolv.conf.before.meta"
  chmod 0600 "$STATE_DIR/resolv.conf.before" "$STATE_DIR/resolv.conf.before.meta"
fi
restart_required=0
if ! dpkg-query -W -f='${db:Status-Status}' resolvconf 2>/dev/null | grep -qx installed \
  || [[ ! -L /etc/resolv.conf ]] \
  || [[ "$(readlink -f /etc/resolv.conf 2>/dev/null || true)" != /run/resolvconf/resolv.conf ]] \
  || [[ ! -f /etc/.pve-ignore.resolv.conf ]] \
  || ! getent hosts "$CLOVER_HOST" >/dev/null 2>&1 \
  || ! getent hosts "$PUBLIC_HOST" >/dev/null 2>&1; then
  restart_required=1
fi
if ! dpkg-query -W -f='${db:Status-Status}' resolvconf 2>/dev/null | grep -qx installed; then
  apt-get update >/dev/null
  apt-get install -y --no-install-recommends resolvconf >/dev/null
fi
command -v resolvconf >/dev/null
resolvconf --enable-updates
resolvconf -u
ln -sfn /run/resolvconf/resolv.conf /etc/resolv.conf
touch /etc/.pve-ignore.resolv.conf
chmod 0644 /etc/.pve-ignore.resolv.conf
[[ -L /etc/resolv.conf ]]
[[ "$(readlink -f /etc/resolv.conf)" == /run/resolvconf/resolv.conf ]]
rm -f /run/anemone-tailscale-dns-converge.result
if [[ "$restart_required" == 0 ]]; then
  printf ok >/run/anemone-tailscale-dns-converge.result
  exit 0
fi
systemctl stop anemone-tailscale-dns-converge.service >/dev/null 2>&1 || true
systemctl reset-failed anemone-tailscale-dns-converge.service >/dev/null 2>&1 || true
systemd-run --unit=anemone-tailscale-dns-converge --collect --no-block \
  /bin/bash -c "set -euo pipefail; sleep 2; systemctl restart tailscaled.service; for _ in \$(seq 1 60); do if getent hosts '$CLOVER_HOST' >/dev/null 2>&1 && getent hosts '$PUBLIC_HOST' >/dev/null 2>&1 && tailscale status --json | jq -e '.BackendState == \"Running\" and .Self.Online == true' >/dev/null; then break; fi; sleep .5; done; getent hosts '$CLOVER_HOST' >/dev/null; getent hosts '$PUBLIC_HOST' >/dev/null; tailscale status --json | jq -e '.BackendState == \"Running\" and .Self.Online == true' >/dev/null; sleep 5; while read -r service port; do curl -sS -o /dev/null --max-time 5 http://127.0.0.1:\$port; tailscale serve drain svc:\$service >/dev/null 2>&1 || true; tailscale serve advertise svc:\$service >/dev/null; tailscale serve --yes --bg --service=svc:\$service --https=443 http://127.0.0.1:\$port >/dev/null; done <<'SERVICES'
mimifit-pocketbase 8090
mimifit-assistant 8093
mimifit-web 8092
SERVICES
printf ok >/run/anemone-tailscale-dns-converge.result" >/dev/null
REMOTE
launch_status=$?
set -e
# Restarting the remote tailscaled process can close its own Tailscale SSH
# transport after the detached convergence unit has been accepted. Only that
# transport status is deferred to the reconnect/result checks below.
[[ "$launch_status" == 0 || "$launch_status" == 255 ]] || exit "$launch_status"
# Do not mistake the still-open pre-restart control connection for recovery.
# The detached unit intentionally waits two seconds before restarting tailscaled.
sleep 3

connected=0
for _ in $(seq 1 80); do
  if tailscale ssh "root@$HOST" true >/dev/null 2>&1; then connected=1; break; fi
  sleep .5
done
[[ "$connected" == 1 ]] || { echo "Anemone did not return after tailscaled restart" >&2; exit 1; }

expected="POCKETBASE_PID=$(printf '%q' "$pocketbase_pid") PIWEB_PID=$(printf '%q' "$piweb_pid") CADDY_PID=$(printf '%q' "$caddy_pid") TELEGRAM_PID=$(printf '%q' "$telegram_pid") CLOVER_HOST=$(printf '%q' "$CLOVER_HOST") PUBLIC_HOST=$(printf '%q' "$PUBLIC_HOST")"
tailscale ssh "root@$HOST" "$expected bash -s" <<'REMOTE'
set -euo pipefail
for _ in $(seq 1 40); do
  [[ "$(cat /run/anemone-tailscale-dns-converge.result 2>/dev/null || true)" == ok ]] && break
  sleep .5
done
[[ "$(cat /run/anemone-tailscale-dns-converge.result 2>/dev/null || true)" == ok ]]
[[ -L /etc/resolv.conf ]]
[[ "$(readlink -f /etc/resolv.conf)" == /run/resolvconf/resolv.conf ]]
test -f /etc/.pve-ignore.resolv.conf
dpkg-query -W -f='${db:Status-Status}' resolvconf | grep -qx installed
getent hosts "$CLOVER_HOST" >/dev/null
getent hosts "$PUBLIC_HOST" >/dev/null
systemctl is-active --quiet tailscaled.service pi-telegram-channel.service mimifit-pocketbase.service mimifit-pi-web.service caddy.service
[[ "$(systemctl show -p MainPID --value mimifit-pocketbase.service)" == "$POCKETBASE_PID" ]]
[[ "$(systemctl show -p MainPID --value mimifit-pi-web.service)" == "$PIWEB_PID" ]]
[[ "$(systemctl show -p MainPID --value caddy.service)" == "$CADDY_PID" ]]
[[ "$(systemctl show -p MainPID --value pi-telegram-channel.service)" == "$TELEGRAM_PID" ]]
[[ "$(pgrep -fc '[p]ython3.*pi_telegram_channel')" == 1 ]]
serve_status="$(tailscale serve status --json)"
for service in svc:mimifit-pocketbase svc:mimifit-assistant svc:mimifit-web; do
  jq -e --arg service "$service" '.Services[$service]' <<<"$serve_status" >/dev/null
done
echo "Anemone MagicDNS converged through resolvconf; application PID boundaries are unchanged."
REMOTE

public_healthy=0
for _ in $(seq 1 30); do
  if curl -fsS --max-time 5 https://host.tailnet.example/api/health >/dev/null \
    && curl -fsS --max-time 5 https://host.tailnet.example/health \
      | jq -e '.runtime == "pi" and .canonicalWritesAllowed == false' >/dev/null \
    && curl -fsS --max-time 5 https://host.tailnet.example/health >/dev/null; then
    public_healthy=1
    break
  fi
  sleep 1
done
[[ "$public_healthy" == 1 ]] || { echo "MimiFit Tailscale service advertisements did not recover" >&2; exit 1; }
