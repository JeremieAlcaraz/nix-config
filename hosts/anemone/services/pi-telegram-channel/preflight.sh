#!/usr/bin/env bash
set -euo pipefail

fail() {
  printf 'pi-telegram preflight failed: %s\n' "$1" >&2
  exit 1
}

[[ "${PI_TELEGRAM_HEALTH_HOST:-}" == "127.0.0.1" ]] || fail health_host
[[ "${PI_TELEGRAM_ISOLATED_PROFILES:-}" == "/etc/pi-telegram-channel/isolated-runtimes.json" ]] || fail isolated_profiles
[[ "${TELEGRAM_BOT_TOKEN_FILE:-}" == "/run/credentials/pi-telegram-channel.service/telegram-token" ]] || fail token_path
[[ "${MIMIFIT_POCKETBASE_URL:-}" == "http://127.0.0.1:8090" ]] || fail pocketbase_url
[[ "${TELEGRAM_ALLOWED_USERS:-}" =~ ^[0-9]+$ ]] || fail allowed_users
[[ -s "$TELEGRAM_BOT_TOKEN_FILE" ]] || fail token_credential
[[ -n "${MIMIFIT_POCKETBASE_IDENTITY:-}" && -n "${MIMIFIT_POCKETBASE_PASSWORD:-}" ]] || fail pocketbase_credentials
[[ -x /opt/pi-telegram-channel/current/node/bin/node ]] || fail node_runtime
[[ -x /opt/pi-telegram-channel/current/bin/pi-telegram-daemon ]] || fail daemon_runtime
[[ -f /opt/mimifit-pi/current/.pi/skills/mimifit-assistant/SKILL.md ]] || fail assistant_skill
[[ -f /opt/mimifit-pi/current/.pi/extensions/mimifit/index.ts ]] || fail assistant_extension
[[ "$(stat -c '%a' /var/lib/pi-telegram-channel/isolated/mimifit/agent/auth.json)" == 600 ]] || fail agent_auth_mode
