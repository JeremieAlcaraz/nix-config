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
agent_dir=/var/lib/pi-telegram-channel/isolated/mimifit/agent
[[ "$(stat -c '%a' "$agent_dir/auth.json")" == 600 ]] || fail agent_auth_mode
mapfile -t model_endpoint < <(python3 - "$agent_dir/models.json" <<'PY'
import json, sys
from urllib.parse import urlparse
base = json.load(open(sys.argv[1], encoding="utf-8"))["providers"]["clover"]["baseUrl"].rstrip("/")
parsed = urlparse(base)
if parsed.scheme != "https" or not parsed.hostname:
    raise SystemExit(1)
print(parsed.hostname)
print(base + "/models")
PY
)
[[ "${#model_endpoint[@]}" == 2 ]] || fail model_config
getent hosts "${model_endpoint[0]}" >/dev/null || fail model_dns
curl -sS -o /dev/null --connect-timeout 5 --max-time 10 "${model_endpoint[1]}" || fail model_endpoint
