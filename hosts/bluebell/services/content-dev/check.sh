#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-full}"
case "$MODE" in
  local|full) ;;
  *) echo "Usage: check.sh [local|full]" >&2; exit 2 ;;
esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
"$ROOT/check-prerequisites.sh"

marker=/srv/j12zcontent/repo/.CONTENT_DEV_MUTAGEN_MIRROR
[[ -r "$marker" ]] || { echo "missing runtime mirror marker: $marker" >&2; exit 1; }
[[ "$(stat -c '%U:%G:%a' "$marker")" == root:contentdev:444 ]] || {
  echo "unsafe runtime mirror marker ownership or mode" >&2
  exit 1
}

for file in /etc/content-dev/content-dev.conf /etc/systemd/system/content-dev.service; do
  [[ -r "$file" ]] || { echo "missing runtime declaration: $file" >&2; exit 1; }
done
systemctl is-enabled --quiet content-dev.service
systemctl is-active --quiet content-dev.service
[[ "$(systemctl show content-dev.service -p User --value)" == contentdev ]]

for file in \
  /srv/j12zcontent/repo/apps/kiwifs/ui/node_modules/.package-lock.json \
  /srv/j12zcontent/repo/apps/kiwifs/ui/dist/index.html \
  /var/lib/content-dev/npm-lock.sha256; do
  [[ -r "$file" ]] || { echo "missing derived runtime artifact: $file" >&2; exit 1; }
done
[[ "$(cat /var/lib/content-dev/npm-lock.sha256)" == "$(sha256sum /srv/j12zcontent/repo/apps/kiwifs/ui/package-lock.json | awk '{print $1}')" ]] || {
  echo "npm dependency stamp does not match package-lock.json" >&2
  exit 1
}

curl --fail --silent --show-error --output /dev/null http://127.0.0.1:3333/health
curl --fail --silent --show-error --output /dev/null http://127.0.0.1:5174/
curl --fail --silent --show-error --output /dev/null http://127.0.0.1:5174/health

listeners="$(ss -H -ltn)"
grep -Fq '127.0.0.1:3333' <<<"$listeners" || { echo "backend is not loopback-only" >&2; exit 1; }
grep -Fq '127.0.0.1:5174' <<<"$listeners" || { echo "Vite is not loopback-only" >&2; exit 1; }
if grep -Eq '(^|[[:space:]])(0\.0\.0\.0|\*):(3333|5174)([[:space:]]|$)' <<<"$listeners" \
  || grep -Eq '100\.[0-9.]+:5174([[:space:]]|$)' <<<"$listeners"; then
  echo "content-dev listener exposed outside loopback" >&2
  exit 1
fi

for process in process-compose air vite; do
  pgrep -u contentdev -f "$process" >/dev/null || { echo "missing runtime process: $process" >&2; exit 1; }
done

if systemctl --failed --no-legend | grep -q .; then
  systemctl --failed --no-pager >&2
  exit 1
fi

if [[ "$MODE" == full ]]; then
  serve_config="$(tailscale serve get-config --all)"
  SERVE_CONFIG="$serve_config" python3 - <<'PY'
import json
import os

config = json.loads(os.environ["SERVE_CONFIG"])
services = config.get("services", config.get("Services", {}))
expected = services.get("svc:dev-content", {})
if "endpoints" in expected:
    endpoints = [expected.get("endpoints", {}).get("tcp:443", "")]
else:
    endpoints = [
        handler.get("Proxy", "")
        for web in expected.get("Web", {}).values()
        for handler in web.get("Handlers", {}).values()
    ]
assert [value.rstrip("/") for value in endpoints] == ["http://127.0.0.1:5174"], endpoints
PY

  funnel_config="$(tailscale funnel status --json)"
  FUNNEL_CONFIG="$funnel_config" python3 - <<'PY'
import json
import os

config = json.loads(os.environ["FUNNEL_CONFIG"])

def funnel_enabled(value):
    if isinstance(value, dict):
        return any(
            ("funnel" in str(key).lower() and bool(child)) or funnel_enabled(child)
            for key, child in value.items()
        )
    if isinstance(value, list):
        return any(funnel_enabled(child) for child in value)
    return False

assert not funnel_enabled(config), config
PY
fi

if [[ "$MODE" == full ]]; then
  printf 'content-dev runtime check OK: UI https://host.tailnet.example\n'
else
  printf 'content-dev local runtime check OK: UI http://127.0.0.1:5174\n'
fi
