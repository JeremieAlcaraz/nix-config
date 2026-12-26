#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
UNIT=content.service
UI_HEALTH="http://127.0.0.1:5174/health"

"$ROOT/check.sh" local

main_pid="$(systemctl show "$UNIT" -p MainPID --value)"
kill -TERM "$main_pid"
for _ in $(seq 1 120); do
  new_main_pid="$(systemctl show "$UNIT" -p MainPID --value)"
  if [[ "$new_main_pid" =~ ^[1-9][0-9]*$ && "$new_main_pid" != "$main_pid" ]] \
    && systemctl is-active --quiet "$UNIT" \
    && curl --fail --silent --output /dev/null "$UI_HEALTH"; then
    echo "content smoke: systemd recovered ($main_pid -> $new_main_pid)"
    "$ROOT/check.sh" local
    echo "content runtime smoke OK"
    exit 0
  fi
  sleep 1
done

systemctl status "$UNIT" --no-pager >&2 || true
journalctl -u "$UNIT" -n 100 --no-pager >&2 || true
exit 1
