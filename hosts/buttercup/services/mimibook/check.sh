#!/usr/bin/env bash
set -euo pipefail

SERVICE="mimibook.service"
BASE_URL="http://127.0.0.1:8765"
APP_ROOT="/opt/daisy-apps/mimibook/app"

systemctl is-active --quiet "$SERVICE"
systemctl is-enabled --quiet "$SERVICE"
[[ "$(systemctl show -p User --value "$SERVICE")" == "mimibook" ]]
[[ "$(/opt/daisy-apps/mimibook/node/bin/node --version)" == "v22.14.0" ]]
[[ "$(/usr/local/bin/typst --version)" == "typst 0.13.1" ]]
[[ -f "$APP_ROOT/build/le-monde-va-vite-pas-nous/book-cover-context.json" ]]
[[ -f "$APP_ROOT/apps/book-pdf-review/public/le-monde-va-vite-pas-nous/book.pdf" ]]

health="$(curl -fsS --max-time 5 "$BASE_URL/__health")"
python3 -c 'import json,sys; p=json.load(sys.stdin); assert p["status"]=="ok" and p["service"]=="mimibook" and p["books"]' <<<"$health"
curl -fsS --max-time 5 "$BASE_URL/" | grep -Fq 'Mimibook'
curl -fsS --max-time 5 "$BASE_URL/review" | grep -Fq '<div id="root"></div>'
curl -fsS --max-time 5 "$BASE_URL/cover" | grep -Fq '/cover-assets/assets/'

listen="$(ss -H -ltn 'sport = :8765')"
grep -Fq '127.0.0.1:8765' <<<"$listen"
if grep -Fq '0.0.0.0:8765' <<<"$listen"; then
  echo "Mimibook must not listen on every interface" >&2
  exit 1
fi
if systemctl --failed --no-legend | grep -Fq "$SERVICE"; then
  echo "Mimibook is present in systemd's failed units" >&2
  exit 1
fi
for runtime in docker podman nerdctl; do
  if command -v "$runtime" >/dev/null 2>&1; then
    echo "Unexpected nested container runtime: $runtime" >&2
    exit 1
  fi
done

echo "Mimibook runtime check passed"
