#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
# shellcheck disable=SC1091
source "$ROOT/hosts/anemone/services/mimifit/web-release.conf"
HOST="${MIMIFIT_HOST:-anemone}"
RELEASE_ID="${MIMIFIT_WEB_SOURCE_REF:0:12}"
ASSISTANT_URL="${MIMIFIT_WEB_ASSISTANT_URL}"
REQUIRE_TAILSCALE="${MIMIFIT_REQUIRE_WEB_TAILSCALE:-1}"
TAILSCALE_URL="${MIMIFIT_WEB_TAILSCALE_URL:-https://host.tailnet.example}"

log() { printf '[anemone-web-check] %s\n' "$*"; }

log "checking isolated native static web runtime on $HOST"
tailscale ssh "root@$HOST" \
  "RELEASE_ID=$(printf '%q' "$RELEASE_ID") SOURCE_REF=$(printf '%q' "$MIMIFIT_WEB_SOURCE_REF") PORT=$(printf '%q' "$MIMIFIT_WEB_PORT") ASSISTANT_PORT=$(printf '%q' "$MIMIFIT_WEB_ASSISTANT_BACKEND_PORT") bash -s" <<'REMOTE'
set -euo pipefail

id caddy >/dev/null
systemctl is-enabled --quiet caddy
systemctl is-active --quiet caddy
[ "$(systemctl show -p User --value caddy)" = "caddy" ]

current="$(readlink -f /opt/mimifit-web/current)"
[ "$current" = "/opt/mimifit-web/releases/$RELEASE_ID" ]
grep -qx "$SOURCE_REF" "$current/SOURCE_REF"
[ -f "$current/dist/index.html" ]
! find "$current/dist" \( -iname '*.env' -o -iname '.env.*' \) -print -quit | grep -q .
if grep -R -I -E -n 'owner@mimifit\.invalid|recovery@mimifit\.invalid|MIMIFIT_IMPORT_PASSWORD|AWS_SECRET_ACCESS_KEY|GARAGE_SECRET|OPENAI_API_KEY|sk-proj-' "$current/dist" >/dev/null; then
  echo "deployed web bundle contains credential-like material" >&2
  exit 1
fi

caddy_config="/etc/caddy/Caddyfile"
[ -f "$caddy_config" ]
grep -Fq "root * /opt/mimifit-web/current/dist" "$caddy_config"
grep -Fq "bind 127.0.0.1" "$caddy_config"

code="$(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/")"
[ "$code" = "200" ]
body="$(curl -fsS --max-time 5 "http://127.0.0.1:$PORT/")"
grep -qi 'MimiFit' <<<"$body"
curl -fsS --max-time 5 "http://127.0.0.1:$ASSISTANT_PORT/health" | jq -e '.status == "ok" and .runtime == "pi" and .canonicalWritesAllowed == false' >/dev/null

listeners="$(ss -ltnH "( sport = :$PORT )")"
[ "$(printf '%s\n' "$listeners" | grep -c .)" = "1" ]
grep -Eq "127\\.0\\.0\\.1:$PORT" <<<"$listeners"
! grep -Eq "(0\\.0\\.0\\.0:$PORT|\\[::\\]:$PORT|100\\.[0-9.]+:$PORT|192\\.168\\.[0-9.]+:$PORT)" <<<"$listeners"

serve_config="$(tailscale serve get-config --all)"
SERVE_CONFIG="$serve_config" PORT="$PORT" REQUIRE_TAILSCALE="${REQUIRE_TAILSCALE:-1}" python3 - <<'PY'
import json
import os

config = json.loads(os.environ["SERVE_CONFIG"])
services = config.get("services", config.get("Services", {}))
expected = services.get("svc:mimifit-web", {})
port = os.environ["PORT"]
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
    assert values == [f"http://127.0.0.1:{port}"], values
else:
    assert values in ([], [f"http://127.0.0.1:{port}"]), values
assert set(services).issubset({"svc:mimifit-pocketbase", "svc:mimifit-assistant", "svc:mimifit-web"}), sorted(services)
PY

! command -v docker >/dev/null 2>&1
! command -v podman >/dev/null 2>&1
! command -v containerd >/dev/null 2>&1
REMOTE

if [[ "$REQUIRE_TAILSCALE" == 1 ]]; then
  log "checking private Tailscale HTTPS health"
  code="$(curl -fsS --max-time 15 -o /dev/null -w '%{http_code}' "$TAILSCALE_URL/")"
  [[ "$code" == "200" ]]
  curl -fsS --max-time 15 "$ASSISTANT_URL/health" | jq -e '.status == "ok" and .runtime == "pi" and .canonicalWritesAllowed == false' >/dev/null
fi

log "OK"
