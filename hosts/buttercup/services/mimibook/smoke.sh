#!/usr/bin/env bash
set -euo pipefail

BASE_URL="http://127.0.0.1:8765"
CHECK="/opt/infra/mimibook/check.sh"

"$CHECK"

rebuild="$(curl -fsS --max-time 180 -X POST "$BASE_URL/__rebuild")"
python3 -c 'import json,sys; p=json.load(sys.stdin); assert p["status"] == "ok", p' <<<"$rebuild"
[[ -s /srv/mimibook/repo/apps/book-pdf-review/public/le-monde-va-vite-pas-nous/book.pdf ]]

backend_pid="$(ss -H -ltnp 'sport = :8766' | grep -o 'pid=[0-9]*' | head -1 | cut -d= -f2)"
[[ -n "$backend_pid" ]]
kill -TERM "$backend_pid"
for _ in $(seq 1 60); do
  if curl -fsS --max-time 2 "$BASE_URL/__health" >/dev/null 2>&1; then break; fi
  sleep 1
done
new_backend_pid="$(ss -H -ltnp 'sport = :8766' | grep -o 'pid=[0-9]*' | head -1 | cut -d= -f2)"
[[ -n "$new_backend_pid" && "$new_backend_pid" != "$backend_pid" ]] || { echo "Process Compose did not recover the backend" >&2; exit 1; }

main_pid="$(systemctl show -p MainPID --value mimibook.service)"
[[ "$main_pid" =~ ^[1-9][0-9]*$ ]]
kill -TERM "$main_pid"
for _ in $(seq 1 60); do
  replacement="$(systemctl show -p MainPID --value mimibook.service)"
  if systemctl is-active --quiet mimibook.service && [[ "$replacement" =~ ^[1-9][0-9]*$ && "$replacement" != "$main_pid" ]] && curl -fsS --max-time 2 "$BASE_URL/__health" >/dev/null 2>&1; then
    break
  fi
  sleep 1
done
replacement="$(systemctl show -p MainPID --value mimibook.service)"
[[ "$replacement" =~ ^[1-9][0-9]*$ && "$replacement" != "$main_pid" ]] || { echo "systemd did not recover Process Compose" >&2; exit 1; }

"$CHECK"
printf 'Mimibook live smoke passed: PDF rebuild, child recovery and systemd recovery\n'
