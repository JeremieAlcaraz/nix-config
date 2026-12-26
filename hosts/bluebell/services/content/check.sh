#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-full}"
case "$MODE" in
  local|full) ;;
  *) echo "Usage: check.sh [local|full]" >&2; exit 2 ;;
esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
"$ROOT/check-prerequisites.sh"

grep -Fq 'kiwifs serve --root /srv/mimicontent/content --host 127.0.0.1 --port 5174 --versioning none' /etc/systemd/system/content.service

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
[[ "$(systemctl show content.service -p WorkingDirectory --value)" == /var/lib/content/runtime ]]
grep -Fqx 'ReadOnlyPaths=/srv/mimicontent' /etc/systemd/system/content.service
if grep -Eq '^ReadWritePaths=/srv/mimicontent(/content.*)?$' /etc/systemd/system/content.service; then
  echo "served contents became writable before #763" >&2
  exit 1
fi

release="$(readlink -f /opt/mimicontent/releases/current)"
[[ "$(stat -c '%U:%G' "$release/kiwifs")" == root:root ]] || { echo "the served release is not root-owned" >&2; exit 1; }
(cd "$release" && sha256sum --check --quiet SHA256SUMS)
served="$(curl --fail --silent --show-error http://127.0.0.1:5174/healthz | jq -r .version)"
[[ "$served" == "$(basename "$release")" ]] || { echo "serving $served instead of $(basename "$release")" >&2; exit 1; }

curl --fail --silent --show-error --output /dev/null http://127.0.0.1:5174/
curl --fail --silent --show-error --output /dev/null http://127.0.0.1:5174/health

listeners="$(ss -H -ltn)"
grep -Fq '127.0.0.1:5174' <<<"$listeners" || { echo "the app is not loopback-only" >&2; exit 1; }
if grep -Eq '(^|[[:space:]])(0\.0\.0\.0|\*):(5174|5274|3433)([[:space:]]|$)' <<<"$listeners" \
  || grep -Eq '100\.[0-9.]+:(5174|5274|3433)([[:space:]]|$)' <<<"$listeners"; then
  echo "content listener exposed outside loopback" >&2
  exit 1
fi

# « static » (sans [Install]) est l’état voulu, et is-enabled l’accepte aussi : comparer le texte.
if [[ "$(systemctl is-enabled content-live-dev.service 2>/dev/null)" == enabled* ]]; then
  echo "the development service must stay on demand" >&2
  exit 1
fi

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
