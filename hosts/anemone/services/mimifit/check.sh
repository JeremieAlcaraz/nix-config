#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
# shellcheck disable=SC1091
source "$ROOT/hosts/anemone/services/mimifit/release.conf"
HOST="${MIMIFIT_HOST:-anemone}"
SERVICE="mimifit-pocketbase.service"
RELEASE_ID="${MIMIFIT_SOURCE_REF:0:12}-pb${POCKETBASE_VERSION}"

log() { printf '[anemone-mimifit-check] %s\n' "$*"; }

log "checking native PocketBase runtime on $HOST"
tailscale ssh "root@$HOST" \
  "PB_VERSION=$(printf '%q' "$POCKETBASE_VERSION") SOURCE_REF=$(printf '%q' "$MIMIFIT_SOURCE_REF") RELEASE_ID=$(printf '%q' "$RELEASE_ID") AUTH_MIGRATION=$(printf '%q' "$MIMIFIT_AUTH_MIGRATION") SPARSE_MEDIA_MIGRATION=$(printf '%q' "$MIMIFIT_SPARSE_MEDIA_MIGRATION") ASSISTANT_PROPOSAL_MIGRATION=$(printf '%q' "$MIMIFIT_ASSISTANT_PROPOSAL_MIGRATION") ASSISTANT_CATALOG_MIGRATION=$(printf '%q' "$MIMIFIT_ASSISTANT_CATALOG_MIGRATION") ROUTINE_CONFIRMATION_MIGRATION=$(printf '%q' "$MIMIFIT_ROUTINE_CONFIRMATION_MIGRATION") SERVICE=$(printf '%q' "$SERVICE") bash -s" <<'REMOTE'
set -euo pipefail

id mimifit >/dev/null
[ "$(getent passwd mimifit | cut -d: -f7)" = "/usr/sbin/nologin" ]
[ "$(systemctl is-enabled "$SERVICE")" = "enabled" ]
systemctl is-active --quiet "$SERVICE"
[ "$(systemctl show -p User --value "$SERVICE")" = "mimifit" ]
pid="$(systemctl show -p MainPID --value "$SERVICE")"
[ -n "$pid" ] && [ "$pid" != 0 ]
[ "$(ps -o user= -p "$pid" | tr -d ' ')" = "mimifit" ]

current="$(readlink -f /opt/mimifit/current)"
[ "$current" = "/opt/mimifit/releases/$RELEASE_ID" ]
grep -qx "$PB_VERSION" "$current/POCKETBASE_VERSION"
grep -qx "$SOURCE_REF" "$current/SOURCE_REF"
grep -qx "$RELEASE_ID" "$current/RELEASE_ID"
[ "$($current/pocketbase --version)" = "pocketbase version $PB_VERSION" ]
[ -f "$current/pb_migrations/$AUTH_MIGRATION" ]
[ -f "$current/pb_migrations/$SPARSE_MEDIA_MIGRATION" ]
[ -f "$current/pb_migrations/$ASSISTANT_PROPOSAL_MIGRATION" ]
[ -f "$current/pb_migrations/$ASSISTANT_CATALOG_MIGRATION" ]
[ -f "$current/pb_migrations/$ROUTINE_CONFIRMATION_MIGRATION" ]
[ ! -e "$current/pb_migrations/1785167742_ownership_probe.js" ]
[ ! -e "$current/pb_migrations/1785167743_operational_fixtures.js" ]

[ "$(stat -c '%U:%G:%a' /var/lib/mimifit)" = "mimifit:mimifit:700" ]
[ "$(stat -c '%U:%G:%a' /var/lib/mimifit/pb_data)" = "mimifit:mimifit:700" ]
[ "$(stat -c '%U:%G:%a' /etc/mimifit/pocketbase-encryption.env)" = "root:root:600" ]
systemctl cat "$SERVICE" | grep -Fq "EnvironmentFile=/etc/mimifit/pocketbase-encryption.env"
systemctl cat "$SERVICE" | grep -Fq -- "--encryptionEnv=MIMIFIT_POCKETBASE_ENCRYPTION_KEY"
migration_count="$(sqlite3 /var/lib/mimifit/pb_data/data.db "SELECT count(*) FROM _migrations WHERE file='$AUTH_MIGRATION';")"
user_count="$(sqlite3 /var/lib/mimifit/pb_data/data.db 'SELECT count(*) FROM users;')"
non_installer_count="$(sqlite3 /var/lib/mimifit/pb_data/data.db "SELECT count(*) FROM _superusers WHERE email != '__pbinstaller@example.com';")"
installer_count="$(sqlite3 /var/lib/mimifit/pb_data/data.db "SELECT count(*) FROM _superusers WHERE email = '__pbinstaller@example.com';")"
sparse_media_migration_count="$(sqlite3 /var/lib/mimifit/pb_data/data.db "SELECT count(*) FROM _migrations WHERE file='$SPARSE_MEDIA_MIGRATION';")"
assistant_proposal_migration_count="$(sqlite3 /var/lib/mimifit/pb_data/data.db "SELECT count(*) FROM _migrations WHERE file='$ASSISTANT_PROPOSAL_MIGRATION';")"
assistant_catalog_migration_count="$(sqlite3 /var/lib/mimifit/pb_data/data.db "SELECT count(*) FROM _migrations WHERE file='$ASSISTANT_CATALOG_MIGRATION';")"
routine_confirmation_migration_count="$(sqlite3 /var/lib/mimifit/pb_data/data.db "SELECT count(*) FROM _migrations WHERE file='$ROUTINE_CONFIRMATION_MIGRATION';")"
[ "$migration_count" = "1" ]
[ "$sparse_media_migration_count" = "1" ]
[ "$assistant_proposal_migration_count" = "1" ]
[ "$assistant_catalog_migration_count" = "1" ]
[ "$routine_confirmation_migration_count" = "1" ]
[ "$user_count" -ge 1 ]
[ "$non_installer_count" -ge 1 ]
[ "$installer_count" = "0" ]

body="$(mktemp)"
trap 'rm -f "$body"' EXIT
code="$(curl -sS --max-time 10 -o "$body" -w '%{http_code}' http://127.0.0.1:8090/api/health)"
[ "$code" = "200" ]
grep -Eq '"code"[[:space:]]*:[[:space:]]*200' "$body"

listeners="$(ss -ltnH '( sport = :8090 )')"
[ "$(printf '%s\n' "$listeners" | grep -c .)" = "1" ]
grep -Eq '127\.0\.0\.1:8090' <<<"$listeners"
! grep -Eq '(0\.0\.0\.0:8090|\[::\]:8090|100\.[0-9.]+:8090)' <<<"$listeners"

serve_config="$(tailscale serve get-config --all)"
SERVE_CONFIG="$serve_config" python3 - <<'PY'
import json
import os

config = json.loads(os.environ["SERVE_CONFIG"])
services = config.get("services", config.get("Services", {}))
expected = services.get("svc:mimifit-pocketbase", {})
if "endpoints" in expected:
    endpoints = [expected.get("endpoints", {}).get("tcp:443", "")]
else:
    endpoints = [
        handler.get("Proxy", "")
        for web in expected.get("Web", {}).values()
        for handler in web.get("Handlers", {}).values()
    ]
assert [value.rstrip("/") for value in endpoints] == ["http://127.0.0.1:8090"], endpoints
assert set(services).issubset({"svc:mimifit-pocketbase", "svc:mimifit-assistant", "svc:mimifit-web"}), sorted(services)
PY
funnel_config="$(tailscale funnel status --json)"
FUNNEL_CONFIG="$funnel_config" python3 - <<'PY'
import json
import os

config = json.loads(os.environ["FUNNEL_CONFIG"])

def funnel_enabled(value):
    if isinstance(value, dict):
        return any(
            ("funnel" in str(key).lower() and bool(child)) or funnel_enabled(child)
            for key, child in value.items()
        )
    if isinstance(value, list):
        return any(funnel_enabled(child) for child in value)
    return False

assert not funnel_enabled(config), config
PY
! command -v docker >/dev/null 2>&1
! command -v podman >/dev/null 2>&1
! command -v containerd >/dev/null 2>&1
test "$(systemctl --failed --no-legend | wc -l)" -eq 0
REMOTE

log "OK"
