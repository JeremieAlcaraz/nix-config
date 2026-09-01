#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
UNIT=oss-live.service

wait_for_recovery() {
  local url="$1" label="$2"
  for _ in $(seq 1 120); do
    if systemctl is-active --quiet "$UNIT" && curl --fail --silent --output /dev/null "$url"; then
      echo "OSS live smoke: $label recovered"
      return 0
    fi
    sleep 1
  done
  echo "OSS live smoke: $label did not recover" >&2
  return 1
}

"$ROOT/check.sh" local

vite_pid="$(pgrep -u oss -f 'node .*/vite' | head -1)"
kill -TERM "$vite_pid"
wait_for_recovery http://127.0.0.1:3010/ Vite

ops_pid="$(pgrep -u oss -f 'aster-ops-bridge.mjs' | head -1)"
kill -TERM "$ops_pid"
wait_for_recovery http://127.0.0.1:8788/health ops-bridge

main_pid="$(systemctl show "$UNIT" -p MainPID --value)"
kill -TERM "$main_pid"
for _ in $(seq 1 120); do
  new_pid="$(systemctl show "$UNIT" -p MainPID --value)"
  if [[ "$new_pid" =~ ^[1-9][0-9]*$ && "$new_pid" != "$main_pid" ]]; then
    wait_for_recovery http://127.0.0.1:3010/ systemd
    "$ROOT/check.sh" local
    echo "OSS personal-live runtime smoke OK"
    exit 0
  fi
  sleep 1
done

systemctl status "$UNIT" --no-pager >&2 || true
journalctl -u "$UNIT" -n 120 --no-pager >&2 || true
exit 1
