#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-full}"
case "$MODE" in
  local|full) ;;
  *) echo "Usage: check.sh [local|full]" >&2; exit 2 ;;
esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
"$ROOT/check-prerequisites.sh"
CONTENT_WORKSPACE_MARKER_SOURCE="$ROOT/.CONTENT_GIT_WORKSPACE" "$ROOT/git-workspace.sh" check

grep -Fqx 'KIWIFS_CONTENT_ROOT=/var/lib/content/repo/content' /etc/content/content.conf
grep -Fqx 'KIWIFS_VERSIONING=none' /etc/content/content.conf

[[ -d /srv/mimicontent/.git && "$(stat -c '%U:%G' /srv/mimicontent)" == root:root ]] || {
  echo "missing root-owned checkout: /srv/mimicontent" >&2
  exit 1
}

for file in /etc/content/content.conf /etc/systemd/system/content.service; do
  [[ -r "$file" ]] || { echo "missing runtime declaration: $file" >&2; exit 1; }
done
systemctl is-enabled --quiet content.service
systemctl is-active --quiet content.service
[[ "$(systemctl show content.service -p User --value)" == contentdev ]]
[[ "$(systemctl show content.service -p WorkingDirectory --value)" == /srv/mimicontent/apps/kiwifs ]]
grep -Fqx 'ReadOnlyPaths=/srv/mimicontent' /etc/systemd/system/content.service
grep -Fqx 'ReadOnlyPaths=/var/lib/content/repo' /etc/systemd/system/content.service
if grep -Fqx 'ReadWritePaths=/var/lib/content/repo' /etc/systemd/system/content.service; then
  echo "durable content workspace became writable before #763" >&2
  exit 1
fi

cache=/var/cache/content/workspace
for file in "$cache/deps/node_modules/.package-lock.json" "$cache/deps/.lock.sha256" "$cache/dist/index.html"; do
  [[ -r "$file" ]] || { echo "missing derived runtime artifact: $file" >&2; exit 1; }
done
ui=/srv/mimicontent/apps/kiwifs/ui
[[ "$(cat "$cache/deps/.lock.sha256")" == "$(cat "$ui/package.json" "$ui/package-lock.json" "$ui/.npmrc" | sha256sum | awk '{print $1}')" ]] || {
  echo "npm dependencies are stale; run python3 hosts/bluebell/services/content/workspace/cutover/manage.py prepare --confirm" >&2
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
  echo "content listener exposed outside loopback" >&2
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
expected = services.get("svc:content", {})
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
  printf 'content runtime check OK: UI https://host.tailnet.example\n'
else
  printf 'content local runtime check OK: UI http://127.0.0.1:5174\n'
fi
