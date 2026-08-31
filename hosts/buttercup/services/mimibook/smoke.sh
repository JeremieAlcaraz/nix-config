#!/usr/bin/env bash
set -euo pipefail

BASE_URL="http://127.0.0.1:8765"
CHECK="/opt/infra/mimibook/check.sh"

"$CHECK"

# Exercise the product's canonical rebuild worker directly. The HTTP request
# signal is tied to the client connection and is intentionally not used as a
# long-running orchestration transport in this host-level recovery smoke.
rebuild="$(runuser -u mimibook -- env \
  HOME=/srv/mimibook \
  PATH=/opt/infra/mimibook/node/bin:/opt/infra/mimibook/bin:/usr/local/bin:/usr/bin:/bin \
  COREPACK_HOME=/var/cache/mimibook/corepack \
  NPM_CONFIG_USERCONFIG=/opt/infra/mimibook/npmrc.public \
  npm_config_store_dir=/var/cache/mimibook/pnpm-store \
  CI=true \
  MIMIBOOK_DATA_ROOT=/var/lib/mimibook \
  PDF_REVIEW_CHAT_ENABLED=false \
  sh -c 'cd /srv/mimibook/repo && exec python3 apps/book-pdf-review/scripts/rebuild_pdf.py')"
python3 -c 'import json,sys; p=json.load(sys.stdin); assert p["status"] == "ok", p' <<<"$rebuild"
curl -fsS --max-time 10 "$BASE_URL/__build-status" | python3 -c 'import json,sys; assert json.load(sys.stdin)["status"] == "ok"'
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
