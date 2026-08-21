#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
# shellcheck disable=SC1091
source "$ROOT/hosts/anemone/services/mimifit/assistant-release.conf"
HOST="${MIMIFIT_HOST:-anemone}"
SERVICE="mimifit-assistant.service"
RELEASE_ID="${MIMIFIT_ASSISTANT_SOURCE_REF:0:12}-node${MIMIFIT_ASSISTANT_NODE_VERSION}"
REQUIRE_TAILSCALE="${MIMIFIT_REQUIRE_ASSISTANT_TAILSCALE:-1}"
TAILSCALE_URL="${MIMIFIT_ASSISTANT_TAILSCALE_URL:-https://host.tailnet.example}"

log() { printf '[anemone-assistant-check] %s\n' "$*"; }

log "checking isolated native assistant runtime on $HOST"
tailscale ssh "root@$HOST" \
  "NODE_VERSION=$(printf '%q' "$MIMIFIT_ASSISTANT_NODE_VERSION") SOURCE_REF=$(printf '%q' "$MIMIFIT_ASSISTANT_SOURCE_REF") RELEASE_ID=$(printf '%q' "$RELEASE_ID") PORT=$(printf '%q' "$MIMIFIT_ASSISTANT_PORT") MODEL=$(printf '%q' "$MIMIFIT_ASSISTANT_MODEL") SERVICE=$(printf '%q' "$SERVICE") REQUIRE_TAILSCALE=$(printf '%q' "$REQUIRE_TAILSCALE") bash -s" <<'REMOTE'
set -euo pipefail

id mimifit-assistant >/dev/null
[ "$(getent passwd mimifit-assistant | cut -d: -f7)" = "/usr/sbin/nologin" ]
[ "$(systemctl is-enabled "$SERVICE")" = "enabled" ]
systemctl is-active --quiet "$SERVICE"
[ "$(systemctl show -p User --value "$SERVICE")" = "mimifit-assistant" ]
pid="$(systemctl show -p MainPID --value "$SERVICE")"
[ -n "$pid" ] && [ "$pid" != 0 ]
[ "$(ps -o user= -p "$pid" | tr -d ' ')" = "mimifit-assistant" ]

current="$(readlink -f /opt/mimifit-assistant/current)"
[ "$current" = "/opt/mimifit-assistant/releases/$RELEASE_ID" ]
grep -qx "$NODE_VERSION" "$current/NODE_VERSION"
grep -qx "$SOURCE_REF" "$current/SOURCE_REF"
grep -qx "$RELEASE_ID" "$current/RELEASE_ID"
[ "$($current/node/bin/node --version)" = "v$NODE_VERSION" ]
[ -f "$current/app/dist/src/server.js" ]
[ -x "$current/assistant-preflight.sh" ]
[ -d "$current/app/node_modules" ]
! find "$current" \( -name '.env' -o -name '.env.*' -o -path '*/app/test/*' -o -path '*/app/src/*.ts' \) -print -quit | grep -q .

config=/etc/mimifit-assistant/assistant.env
[ "$(stat -c '%U:%G:%a' "$config")" = "root:root:600" ]
systemctl cat "$SERVICE" | grep -Fq "EnvironmentFile=$config"
# shellcheck disable=SC1090
source "$config"
[ "${MIMIFIT_ASSISTANT_MODE:-}" = "openai" ]
[ "${MIMIFIT_ASSISTANT_PORT:-}" = "$PORT" ]
[ "${MIMIFIT_POCKETBASE_URL:-}" = "http://127.0.0.1:8090" ]
[ "${OPENAI_MODEL:-}" = "$MODEL" ]
[[ "${OPENAI_API_KEY:-}" =~ ^sk-[A-Za-z0-9_-]+$ && ${#OPENAI_API_KEY} -ge 23 && ${#OPENAI_API_KEY} -le 515 ]]
unset OPENAI_API_KEY MIMIFIT_POCKETBASE_PASSWORD MIMIFIT_POCKETBASE_TOKEN

body="$(mktemp)"
trap 'rm -f "$body"' EXIT
code="$(curl -sS --max-time 10 -o "$body" -w '%{http_code}' "http://127.0.0.1:$PORT/health")"
[ "$code" = "200" ]
jq -e '.status == "ok" and .mode == "openai" and .providerConfigured == true and .canonicalWritesAllowed == false' "$body" >/dev/null
curl -fsS --max-time 5 http://127.0.0.1:8090/api/health | jq -e '.code == 200' >/dev/null

listeners="$(ss -ltnH "( sport = :$PORT )")"
[ "$(printf '%s\n' "$listeners" | grep -c .)" = "1" ]
grep -Eq "127\\.0\\.0\\.1:$PORT" <<<"$listeners"
! grep -Eq "(0\\.0\\.0\\.0:$PORT|\\[::\\]:$PORT|100\\.[0-9.]+:$PORT|192\\.168\\.[0-9.]+:$PORT)" <<<"$listeners"

args="$(tr '\0' ' ' <"/proc/$pid/cmdline")"
! grep -Eq 'OPENAI_API_KEY|sk-[A-Za-z0-9_-]{20,}' <<<"$args"
! journalctl -u "$SERVICE" --no-pager | grep -Eq 'sk-[A-Za-z0-9_-]{20,}|OPENAI_API_KEY='

serve_config="$(tailscale serve get-config --all)"
SERVE_CONFIG="$serve_config" REQUIRE_TAILSCALE="$REQUIRE_TAILSCALE" python3 - <<'PY'
import json
import os

config = json.loads(os.environ["SERVE_CONFIG"])
services = config.get("services", config.get("Services", {}))
expected = services.get("svc:mimifit-assistant", {})
if "endpoints" in expected:
    endpoints = [expected.get("endpoints", {}).get("tcp:443", "")]
else:
    endpoints = [
        handler.get("Proxy", "")
        for web in expected.get("Web", {}).values()
        for handler in web.get("Handlers", {}).values()
    ]
values = [value.rstrip("/") for value in endpoints if value]
if os.environ["REQUIRE_TAILSCALE"] == "1":
    assert values == ["http://127.0.0.1:8091"], values
else:
    assert values in ([], ["http://127.0.0.1:8091"]), values
assert set(services).issubset({"svc:mimifit-pocketbase", "svc:mimifit-assistant", "svc:mimifit-web"}), sorted(services)
PY

funnel_config="$(tailscale funnel status --json)"
FUNNEL_CONFIG="$funnel_config" python3 - <<'PY'
import json
import os

config = json.loads(os.environ["FUNNEL_CONFIG"])
def funnel_enabled(value):
    if isinstance(value, dict):
        return any(("funnel" in str(key).lower() and bool(child)) or funnel_enabled(child) for key, child in value.items())
    if isinstance(value, list):
        return any(funnel_enabled(child) for child in value)
    return False
assert not funnel_enabled(config), config
PY

! command -v docker >/dev/null 2>&1
! command -v podman >/dev/null 2>&1
! command -v containerd >/dev/null 2>&1
REMOTE

if [[ "$REQUIRE_TAILSCALE" == 1 ]]; then
  log "checking private Tailscale HTTPS health"
  curl -fsS --max-time 15 "$TAILSCALE_URL/health" | jq -e '.status == "ok" and .mode == "openai" and .canonicalWritesAllowed == false' >/dev/null
fi

log "OK"
