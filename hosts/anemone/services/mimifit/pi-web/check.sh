#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../.." && pwd)"
source "$ROOT/hosts/anemone/services/mimifit/pi-web/release.conf"
HOST="${MIMIFIT_PI_WEB_HOST:-anemone}"
RID="${MIMIFIT_PI_WEB_SOURCE_REF:0:12}-node${MIMIFIT_PI_WEB_NODE_VERSION}"
PUBLIC_URL="${MIMIFIT_ASSISTANT_TAILSCALE_URL:-https://host.tailnet.example}"

"$ROOT/hosts/anemone/scripts/remote-readonly.sh" "$HOST" <<REMOTE
set -euo pipefail
service=mimifit-pi-web.service
systemctl is-enabled --quiet "\$service"
systemctl is-active --quiet "\$service"
[[ "\$(systemctl show -p User --value "\$service")" == "mimifit-pi-web" ]]
[[ "\$(systemctl show -p MainPID --value "\$service")" =~ ^[1-9][0-9]*\$ ]]
[[ "\$(readlink -f /opt/mimifit-pi-web/current)" == "/opt/mimifit-pi-web/releases/$RID" ]]
[[ "\$(stat -c '%U:%G:%a' /var/lib/mimifit-pi-web)" == "mimifit-pi-web:mimifit-pi-web:700" ]]
[[ "\$(stat -c '%U:%G:%a' /var/lib/mimifit-pi-web/agent/models.json)" == "mimifit-pi-web:mimifit-pi-web:600" ]]
[[ ! -e /var/lib/mimifit-pi-web/isolated/mimifit ]]
grep -Fqx 'Wants=network-online.target mimifit-pocketbase.service' /etc/systemd/system/mimifit-pi-web.service
! grep -Fqx 'Requires=mimifit-pocketbase.service' /etc/systemd/system/mimifit-pi-web.service
curl -fsS http://127.0.0.1:$MIMIFIT_PI_WEB_PORT/health | jq -e '.status == "ok" and .runtime == "pi" and .canonicalWritesAllowed == false' >/dev/null
curl -fsS http://127.0.0.1:8090/api/health | jq -e '.code == 200' >/dev/null
! systemctl list-unit-files mimifit-assistant.service --no-legend | grep -q '^mimifit-assistant.service'
! test -e /opt/mimifit-assistant
! test -e /etc/mimifit-assistant
! id mimifit-assistant >/dev/null 2>&1
! systemctl list-unit-files mimifit-pi-web-canary.service --no-legend | grep -q '^mimifit-pi-web-canary.service'
! test -e /opt/mimifit-pi-web-canary
! test -e /etc/mimifit-pi-web-canary
! test -e /var/lib/mimifit-pi-web-canary
! id mimifit-pi-web-canary >/dev/null 2>&1
serve_config="\$(tailscale serve get-config --all)"
SERVE_CONFIG="\$serve_config" python3 - <<'PY'
import json
import os
config = json.loads(os.environ["SERVE_CONFIG"])
services = config.get("services", config.get("Services", {}))
expected = services.get("svc:mimifit-assistant", {})
if "endpoints" in expected:
    values = [expected.get("endpoints", {}).get("tcp:443", "")]
else:
    values = [handler.get("Proxy", "") for web in expected.get("Web", {}).values() for handler in web.get("Handlers", {}).values()]
assert [value.rstrip("/") for value in values if value] == ["http://127.0.0.1:$MIMIFIT_PI_WEB_PORT"], values
PY
! journalctl -u "\$service" --no-pager | grep -Eq '([0-9]{8,10}:[A-Za-z0-9_-]{20,}|sk-[A-Za-z0-9_-]{20,}|cpa_[A-Za-z0-9_-]{8,}|MIMIFIT_POCKETBASE_PASSWORD=)'
REMOTE
curl -fsS --max-time 15 "$PUBLIC_URL/health" | jq -e '.status == "ok" and .runtime == "pi" and .canonicalWritesAllowed == false' >/dev/null
printf 'MimiFit Pi Web production check passed: final service is public, legacy/canary artifacts are absent, and canonical writes remain review-only.\n'
