#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../.." && pwd)"
source "$ROOT/hosts/anemone/services/mimifit/pi-web-canary/release.conf"
source "$ROOT/hosts/anemone/services/mimifit/assistant-release.conf"
HOST="${MIMIFIT_PI_WEB_HOST:-anemone}"
RID="${MIMIFIT_PI_WEB_SOURCE_REF:0:12}-node${MIMIFIT_PI_WEB_NODE_VERSION}"
LEGACY_RID="${MIMIFIT_ASSISTANT_SOURCE_REF:0:12}-node${MIMIFIT_ASSISTANT_NODE_VERSION}"
PUBLIC_URL="${MIMIFIT_ASSISTANT_TAILSCALE_URL:-https://host.tailnet.example}"

"$ROOT/hosts/anemone/scripts/remote-readonly.sh" "$HOST" <<REMOTE
set -euo pipefail
service=mimifit-pi-web-canary.service
legacy=mimifit-assistant.service
systemctl is-active --quiet "\$service"
[[ "\$(systemctl show -p User --value "\$service")" == "mimifit-pi-web-canary" ]]
[[ "\$(systemctl show -p MainPID --value "\$service")" =~ ^[1-9][0-9]*\$ ]]
[[ "\$(readlink -f /opt/mimifit-pi-web-canary/current)" == "/opt/mimifit-pi-web-canary/releases/$RID" ]]
[[ "\$(stat -c '%U:%G:%a' /var/lib/mimifit-pi-web-canary)" == "mimifit-pi-web-canary:mimifit-pi-web-canary:700" ]]
[[ "\$(stat -c '%U:%G:%a' /var/lib/mimifit-pi-web-canary/agent/models.json)" == "mimifit-pi-web-canary:mimifit-pi-web-canary:600" ]]
[[ ! -e /var/lib/mimifit-pi-web-canary/isolated/mimifit ]]
grep -Fqx 'Wants=network-online.target mimifit-pocketbase.service' /etc/systemd/system/mimifit-pi-web-canary.service
! grep -Fqx 'Requires=mimifit-pocketbase.service' /etc/systemd/system/mimifit-pi-web-canary.service
curl -fsS http://127.0.0.1:$MIMIFIT_PI_WEB_PORT/health | jq -e '.status == "ok" and .runtime == "pi" and .canonicalWritesAllowed == false' >/dev/null
curl -fsS http://127.0.0.1:8090/api/health | jq -e '.code == 200' >/dev/null
! systemctl is-active --quiet "\$legacy"
[[ "\$(systemctl is-enabled "\$legacy" || true)" == disabled ]]
[[ "\$(readlink -f /opt/mimifit-assistant/current)" == "/opt/mimifit-assistant/releases/$LEGACY_RID" ]]
[[ -s /etc/mimifit-assistant/assistant.env ]]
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
printf 'MimiFit Pi Web production check passed: isolated Pi runtime is public, legacy rollback is stopped, and canonical writes remain review-only.\n'
