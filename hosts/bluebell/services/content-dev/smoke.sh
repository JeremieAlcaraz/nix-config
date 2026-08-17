#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
UNIT=content-dev.service
TAILSCALE_IP="$(tailscale ip -4 | head -1)"
UI_HEALTH="http://$TAILSCALE_IP:5174/health"

wait_for_pid_change() {
  local pattern="$1" old_pid="$2" label="$3"
  for _ in $(seq 1 120); do
    new_pid="$(pgrep -u contentdev -f "$pattern" | head -1 || true)"
    if [[ -n "$new_pid" && "$new_pid" != "$old_pid" ]] \
      && curl --fail --silent --output /dev/null "$UI_HEALTH"; then
      echo "content-dev smoke: $label recovered ($old_pid -> $new_pid)"
      return 0
    fi
    sleep 1
  done
  echo "content-dev smoke: $label did not recover" >&2
  return 1
}

"$ROOT/check.sh"

vite_pattern='node .*/vite'
vite_pid="$(pgrep -u contentdev -f "$vite_pattern" | head -1)"
kill -TERM "$vite_pid"
wait_for_pid_change "$vite_pattern" "$vite_pid" Vite

backend_pattern='./tmp/kiwifs serve'
backend_pid="$(pgrep -u contentdev -f "$backend_pattern" | head -1)"
kill -TERM "$backend_pid"
wait_for_pid_change "$backend_pattern" "$backend_pid" backend

main_pid="$(systemctl show "$UNIT" -p MainPID --value)"
kill -TERM "$main_pid"
for _ in $(seq 1 120); do
  new_main_pid="$(systemctl show "$UNIT" -p MainPID --value)"
  if [[ "$new_main_pid" =~ ^[1-9][0-9]*$ && "$new_main_pid" != "$main_pid" ]] \
    && systemctl is-active --quiet "$UNIT" \
    && curl --fail --silent --output /dev/null "$UI_HEALTH"; then
    echo "content-dev smoke: systemd recovered ($main_pid -> $new_main_pid)"
    "$ROOT/check.sh"
    echo "content-dev runtime smoke OK"
    exit 0
  fi
  sleep 1
done

systemctl status "$UNIT" --no-pager >&2 || true
journalctl -u "$UNIT" -n 100 --no-pager >&2 || true
exit 1
