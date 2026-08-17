#!/usr/bin/env bash
set -euo pipefail

[[ "${PI_TELEGRAM_HEALTH_HOST:-}" == "127.0.0.1" ]]
[[ "${PI_TELEGRAM_ISOLATED_PROFILES:-}" == "/etc/pi-telegram-channel/isolated-runtimes.json" ]]
[[ "${TELEGRAM_BOT_TOKEN_FILE:-}" == "/run/credentials/pi-telegram-channel.service/telegram-token" ]]
[[ "${MIMIFIT_POCKETBASE_URL:-}" == "http://127.0.0.1:8090" ]]
[[ "${TELEGRAM_ALLOWED_USERS:-}" =~ ^[0-9]+$ ]]
[[ -s "$TELEGRAM_BOT_TOKEN_FILE" ]]
[[ -n "${MIMIFIT_POCKETBASE_IDENTITY:-}" && -n "${MIMIFIT_POCKETBASE_PASSWORD:-}" ]]
[[ -x /opt/pi-telegram-channel/current/node/bin/node ]]
[[ -x /opt/pi-telegram-channel/current/bin/pi-telegram-daemon ]]
[[ -f /opt/mimifit-pi/current/.pi/skills/mimifit-assistant/SKILL.md ]]
[[ -f /opt/mimifit-pi/current/.pi/extensions/mimifit-assistant/index.ts ]]
[[ "$(stat -c '%a' /var/lib/pi-telegram-channel/isolated/mimifit/agent/auth.json)" == 600 ]]
