#!/usr/bin/env bash
set -euo pipefail

BASE_URL="http://127.0.0.1:8765"
CHECK="/opt/infra/mimibook/check.sh"
log() { printf 'mimibook-smoke: %s\n' "$*"; }
fail() { echo "mimibook-smoke: $*" >&2; exit 1; }
listener_pid() {
  local port="$1" output pid
  output="$(ss -H -ltnp "sport = :$port")"
  pid="$(sed -n 's/.*pid=\([0-9][0-9]*\).*/\1/p' <<<"$output")"
  [[ "$pid" =~ ^[1-9][0-9]*$ ]] || return 1
  printf '%s\n' "$pid"
}

"$CHECK"

# Exercise the product's canonical rebuild worker directly. The HTTP request
# signal is tied to the client connection and is intentionally not used as a
# long-running orchestration transport in this host-level recovery smoke.
log "running canonical PDF rebuild"
rebuild="$(runuser -u mimibook -- env \
  HOME=/srv/mimibook \
  PATH=/opt/infra/mimibook/node/bin:/opt/infra/mimibook/bin:/usr/local/bin:/usr/bin:/bin \
  COREPACK_HOME=/var/cache/mimibook/corepack \
  NPM_CONFIG_USERCONFIG=/opt/infra/mimibook/npmrc.public \
  pnpm_config_store_dir=/var/cache/mimibook/pnpm-store \
  CI=true \
  MIMIBOOK_DATA_ROOT=/var/lib/mimibook \
  PDF_REVIEW_CHAT_ENABLED=false \
  sh -c 'cd /srv/mimibook/repo && exec python3 apps/book-pdf-review/scripts/rebuild_pdf.py')"
python3 -c 'import json,sys; p=json.load(sys.stdin); assert p["status"] == "ok", p' <<<"$rebuild" || fail "canonical PDF rebuild returned an invalid result"
build_status="$(curl -fsS --max-time 10 "$BASE_URL/__build-status")"
python3 -c 'import json,sys; assert json.load(sys.stdin)["status"] == "ok"' <<<"$build_status" || fail "published build status is not OK"
[[ -s /srv/mimibook/repo/apps/book-pdf-review/public/le-monde-va-vite-pas-nous/book.pdf ]] || fail "rebuilt PDF is missing"
log "PDF rebuild and status route OK"

backend_pid="$(listener_pid 8766)" || fail "cannot resolve backend listener PID"
log "terminating backend PID $backend_pid"
kill -TERM "$backend_pid"
for _ in $(seq 1 60); do
  new_backend_pid="$(listener_pid 8766 2>/dev/null || true)"
  if [[ "$new_backend_pid" =~ ^[1-9][0-9]*$ && "$new_backend_pid" != "$backend_pid" ]] && curl -fsS --max-time 2 "$BASE_URL/__health" >/dev/null 2>&1; then break; fi
  sleep 1
done
new_backend_pid="$(listener_pid 8766 2>/dev/null || true)"
[[ "$new_backend_pid" =~ ^[1-9][0-9]*$ && "$new_backend_pid" != "$backend_pid" ]] || fail "Process Compose did not recover the backend"
log "Process Compose recovered backend as PID $new_backend_pid"

main_pid="$(systemctl show -p MainPID --value mimibook.service)"
[[ "$main_pid" =~ ^[1-9][0-9]*$ ]] || fail "invalid systemd MainPID"
log "terminating Process Compose PID $main_pid"
kill -TERM "$main_pid"
for _ in $(seq 1 60); do
  replacement="$(systemctl show -p MainPID --value mimibook.service)"
  if systemctl is-active --quiet mimibook.service && [[ "$replacement" =~ ^[1-9][0-9]*$ && "$replacement" != "$main_pid" ]] && curl -fsS --max-time 2 "$BASE_URL/__health" >/dev/null 2>&1; then
    break
  fi
  sleep 1
done
replacement="$(systemctl show -p MainPID --value mimibook.service)"
[[ "$replacement" =~ ^[1-9][0-9]*$ && "$replacement" != "$main_pid" ]] || fail "systemd did not recover Process Compose"
log "systemd recovered Process Compose as PID $replacement"

"$CHECK"
printf 'Mimibook live smoke passed: PDF rebuild, child recovery and systemd recovery\n'
