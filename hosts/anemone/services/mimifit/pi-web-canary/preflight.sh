#!/usr/bin/env bash
set -euo pipefail

[[ "${MIMIFIT_ASSISTANT_MODE:-}" == "disabled" ]]
[[ "${MIMIFIT_ASSISTANT_RUNTIME:-}" == "pi" ]]
[[ "${MIMIFIT_ASSISTANT_PORT:-}" == "8093" ]]
[[ "${MIMIFIT_POCKETBASE_URL:-}" == "http://127.0.0.1:8090" ]]
[[ "${MIMIFIT_PI_AGENT_DIR:-}" == "/var/lib/mimifit-pi-web-canary/agent" ]]
[[ -x /opt/mimifit-pi-web-canary/current/node/bin/node ]]
[[ -f /opt/mimifit-pi-web-canary/current/product/apps/assistants/custom-ai-sdk/dist/src/server.js ]]
[[ -f /opt/mimifit-pi-web-canary/current/product/.pi/extensions/mimifit/index.ts ]]
[[ -f /opt/mimifit-pi-web-canary/current/product/.pi/skills/mimifit-assistant/SKILL.md ]]
[[ -f /var/lib/mimifit-pi-web-canary/agent/models.json ]]
[[ -f /var/lib/mimifit-pi-web-canary/agent/settings.json ]]
[[ -d /var/lib/mimifit-pi-web-canary/agent/web-cwd ]]
[[ -s "${CREDENTIALS_DIRECTORY:?missing credentials directory}/clover-api-key" ]]
grep -Fq '"clover"' /var/lib/mimifit-pi-web-canary/agent/models.json
grep -Fq '!cat /run/credentials/mimifit-pi-web-canary.service/clover-api-key' /var/lib/mimifit-pi-web-canary/agent/models.json
