#!/usr/bin/env bash
set -euo pipefail

[[ "${MIMIFIT_ASSISTANT_RUNTIME:-}" == "pi" ]]
[[ "${MIMIFIT_ASSISTANT_PORT:-}" == "8093" ]]
[[ "${MIMIFIT_POCKETBASE_URL:-}" == "http://127.0.0.1:8090" ]]
[[ "${MIMIFIT_PI_AGENT_DIR:-}" == "/var/lib/mimifit-pi-web/agent" ]]
[[ -x /opt/mimifit-pi-web/current/node/bin/node ]]
[[ -f /opt/mimifit-pi-web/current/product/apps/assistants/pi-web/dist/src/server.js ]]
[[ -f /opt/mimifit-pi-web/current/product/.pi/extensions/mimifit/index.ts ]]
[[ -f /opt/mimifit-pi-web/current/product/.pi/skills/mimifit-assistant/SKILL.md ]]
[[ -f /var/lib/mimifit-pi-web/agent/models.json ]]
[[ -f /var/lib/mimifit-pi-web/agent/settings.json ]]
[[ -d /var/lib/mimifit-pi-web/agent/web-cwd ]]
[[ -s "${CREDENTIALS_DIRECTORY:?missing credentials directory}/clover-api-key" ]]
grep -Fq '"clover"' /var/lib/mimifit-pi-web/agent/models.json
grep -Fq '!cat /run/credentials/mimifit-pi-web.service/clover-api-key' /var/lib/mimifit-pi-web/agent/models.json
