#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
DIR="$ROOT/hosts/anemone/services/pi-telegram-channel"
source "$DIR/release.conf"
HOST="${PI_TELEGRAM_HOST:-anemone}"
CONFIRM="MIMIFIT-PI-TELEGRAM-CUTOVER"

case "$MODE" in
  dry-run)
    cat <<EOF
DRY RUN: prepare the single Pi Telegram poller on $HOST for a controlled release update.
  stop:   verify boundaries, stop the active poller, and require its socket/process to disappear
  resume: start the currently selected release after an aborted stage/rollback and validate health
PocketBase, Pi Web and Caddy must remain active with unchanged PIDs.
EOF
    exit 0
    ;;
  stop|resume)
    [[ "$CONFIRMATION" == "$CONFIRM" ]] || { echo "confirmation must be $CONFIRM" >&2; exit 2; }
    ;;
  *)
    echo "Usage: $0 [dry-run|stop|resume] [confirmation]" >&2
    exit 2
    ;;
esac

if [[ "$MODE" == stop ]]; then
  [[ -f "$DIR/daemon.env" ]] || { echo "missing ignored deployment input: $DIR/daemon.env" >&2; exit 1; }
  actual_daemon_env_sha="$(shasum -a 256 "$DIR/daemon.env" | awk '{print $1}')"
  [[ "$actual_daemon_env_sha" == "$PI_TELEGRAM_DAEMON_ENV_SHA256" ]] || { echo "daemon.env checksum mismatch; refusing to stop the production poller" >&2; exit 1; }
  daemon_env_mode="$(stat -f '%Lp' "$DIR/daemon.env" 2>/dev/null || stat -c '%a' "$DIR/daemon.env")"
  [[ "$daemon_env_mode" == 600 ]] || { echo "daemon.env mode must be 600; refusing to stop the production poller" >&2; exit 1; }
fi

tailscale ssh "root@$HOST" "MODE=$(printf '%q' "$MODE") bash -s" <<'REMOTE'
set -euo pipefail
service=pi-telegram-channel.service
pb_pid="$(systemctl show -p MainPID --value mimifit-pocketbase.service)"
web_pid="$(systemctl show -p MainPID --value mimifit-pi-web.service)"
caddy_pid="$(systemctl show -p MainPID --value caddy.service)"
for pid in "$pb_pid" "$web_pid" "$caddy_pid"; do [[ "$pid" =~ ^[1-9][0-9]*$ ]]; done

assert_boundaries() {
  [[ "$(systemctl show -p MainPID --value mimifit-pocketbase.service)" == "$pb_pid" ]]
  [[ "$(systemctl show -p MainPID --value mimifit-pi-web.service)" == "$web_pid" ]]
  [[ "$(systemctl show -p MainPID --value caddy.service)" == "$caddy_pid" ]]
}

if [[ "$MODE" == stop ]]; then
  systemctl is-active --quiet "$service"
  [[ "$(pgrep -fc '[p]ython3.*pi_telegram_channel')" == 1 ]]
  systemctl stop "$service"
  for _ in $(seq 1 40); do
    if [[ "$(pgrep -fc '[p]ython3.*pi_telegram_channel' || true)" == 0 ]] && [[ ! -S /run/pi-telegram-channel/daemon.sock ]]; then
      assert_boundaries
      echo "Pi Telegram poller stopped cleanly; production boundaries are unchanged."
      exit 0
    fi
    sleep .25
  done
  echo "Pi Telegram poller did not stop cleanly" >&2
  exit 1
fi

[[ "$(pgrep -fc '[p]ython3.*pi_telegram_channel' || true)" == 0 ]]
test ! -S /run/pi-telegram-channel/daemon.sock
systemctl enable --now "$service"
healthy=0
for _ in $(seq 1 80); do
  if /opt/pi-telegram-channel/current/bin/pi-telegram-healthcheck >/dev/null 2>&1 && systemctl is-active --quiet "$service"; then
    healthy=1
    break
  fi
  sleep .5
done
[[ "$healthy" == 1 ]]
[[ "$(pgrep -fc '[p]ython3.*pi_telegram_channel')" == 1 ]]
assert_boundaries
echo "Pi Telegram current release resumed; exactly one poller is active."
REMOTE
