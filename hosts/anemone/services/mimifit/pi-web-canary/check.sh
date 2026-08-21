#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../.." && pwd)"
source "$ROOT/hosts/anemone/services/mimifit/pi-web-canary/release.conf"
HOST="${MIMIFIT_PI_WEB_HOST:-anemone}"
RID="${MIMIFIT_PI_WEB_SOURCE_REF:0:12}-node${MIMIFIT_PI_WEB_NODE_VERSION}"

"$ROOT/hosts/anemone/scripts/remote-readonly.sh" "$HOST" <<REMOTE
set -euo pipefail
service=mimifit-pi-web-canary.service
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
curl -fsS http://127.0.0.1:8091/health | jq -e '.status == "ok" and .mode == "openai" and .providerConfigured == true and .canonicalWritesAllowed == false' >/dev/null
! tailscale serve status --json | grep -q '127.0.0.1:$MIMIFIT_PI_WEB_PORT'
! journalctl -u "\$service" --no-pager | grep -Eq '([0-9]{8,10}:[A-Za-z0-9_-]{20,}|sk-[A-Za-z0-9_-]{20,}|cpa_[A-Za-z0-9_-]{8,}|MIMIFIT_POCKETBASE_PASSWORD=)'
REMOTE
printf 'MimiFit Pi Web canary check passed: isolated runtime, Pi health, legacy rollback and no Tailscale publication validated.\n'
