#!/usr/bin/env bash
set -euo pipefail

SERVICE=mimihome.service
SOURCE=/srv/mimihome/repo
INSTALL=/opt/infra/mimihome
# shellcheck disable=SC1091
source "$INSTALL/runtime-versions.conf"

diagnose() {
  local rc="${1:-1}"
  trap - ERR
  systemctl status "$SERVICE" --no-pager >&2 || true
  journalctl -u "$SERVICE" -n 120 --no-pager >&2 || true
  exit "$rc"
}
trap 'rc=$?; printf "runtime check failed at line %s (exit %s)\n" "$LINENO" "$rc" >&2; diagnose "$rc"' ERR

systemctl is-active --quiet "$SERVICE" || diagnose
systemctl is-enabled --quiet "$SERVICE"
[[ -f "$SOURCE/.MIMIHOME_MUTAGEN_MIRROR" ]]
[[ "$(stat -c '%U:%G:%a' "$SOURCE/.MIMIHOME_MUTAGEN_MIRROR")" == root:mimihome:444 ]]
[[ -d "$SOURCE/node_modules" && ! -L "$SOURCE/node_modules" ]]
[[ -z "$(find "$SOURCE/node_modules" -mindepth 1 -print -quit)" ]]
grep -Fq 'BindPaths=/var/cache/mimihome/deps-workspace/node_modules:/srv/mimihome/repo/node_modules' /etc/systemd/system/mimihome.service
[[ -d /var/lib/mimihome/pocketbase && ! -L /var/lib/mimihome/pocketbase ]]
[[ -d /var/lib/mimihome/agent && ! -L /var/lib/mimihome/agent ]]
[[ "$(stat -c '%U:%G:%a' /var/lib/mimihome/agent)" == mimihome:mimihome:700 ]]
[[ ! -e /var/lib/mimihome/agent/auth.json && ! -L /var/lib/mimihome/agent/auth.json ]]
for credential in model-api-key bootstrap-email bootstrap-password mimiremind.env; do
  [[ "$(stat -c '%U:%G:%a' "/etc/mimihome/$credential")" == root:root:600 ]]
done
grep -Fqx 'EnvironmentFile=/etc/mimihome/mimiremind.env' /etc/systemd/system/mimihome.service
grep -Fxq 'MIMIREMIND_URL=https://host.tailnet.example' /etc/mimihome/mimiremind.env
grep -Eq '^MIMIREMIND_API_TOKEN=mmr_[A-Za-z0-9_-]+$' /etc/mimihome/mimiremind.env
for file in models.json settings.json; do
  [[ "$(stat -c '%U:%G:%a' "/var/lib/mimihome/agent/$file")" == mimihome:mimihome:600 ]]
done

grep -Fq '!cat /run/credentials/mimihome.service/model-api-key' /var/lib/mimihome/agent/models.json
grep -Fxq 'MIMIHOME_PB_SERVE_MIGRATIONS_DIR=/var/lib/mimihome/runtime-migrations' /etc/mimihome/runtime.env
grep -Fxq 'GRIDFLOW_AUTH_MODE=local' /etc/mimihome/runtime.env
grep -Fxq 'GRIDFLOW_PI_AUTH_PATH=/run/mimihome/auth.json' /etc/mimihome/runtime.env
grep -Fxq 'GRIDFLOW_BOOTSTRAP_EMAIL_FILE=/run/credentials/mimihome.service/bootstrap-email' /etc/mimihome/runtime.env
grep -Fxq 'GRIDFLOW_BOOTSTRAP_PASSWORD_FILE=/run/credentials/mimihome.service/bootstrap-password' /etc/mimihome/runtime.env
grep -Fxq 'MIMIMACRO_ALLOWED_CALLBACKS=https://host.tailnet.example/v1/destinations/mimihome/callback' /etc/mimihome/runtime.env
[[ -d /var/lib/mimihome/runtime-migrations ]]
[[ -z "$(find /var/lib/mimihome/runtime-migrations -mindepth 1 -print -quit)" ]]
if grep -Eq '^MIMIHOME_MIGRATION_APPROVED=' /etc/mimihome/runtime.env; then
  echo 'long-running runtime must not carry migration approval' >&2
  exit 1
fi
if systemctl show "$SERVICE" -p Environment --value | grep -Eq 'CLOVER_API_KEY|model-api-key='; then
  echo 'model credential leaked into the service environment' >&2
  exit 1
fi

"$INSTALL/node/bin/node" --version | grep -Fxq "v$NODE_VERSION"
(
  cd "$SOURCE"
  PATH="$INSTALL/node/bin:/usr/bin:/bin" COREPACK_HOME="$INSTALL/corepack" \
    "$INSTALL/node/bin/pnpm" --version | grep -Fxq "$PNPM_VERSION"
)
[[ "$("$INSTALL/bin/process-compose" version 2>&1)" == *"v$PROCESS_COMPOSE_VERSION"* ]]
[[ "$("$INSTALL/bin/pocketbase" --version 2>&1)" == *"$POCKETBASE_VERSION"* ]]

for port in 5173 8090 8091; do
  ss -ltnH "( sport = :$port )" | grep -Fq "127.0.0.1:$port" || diagnose
  if ss -ltnH "( sport = :$port )" | awk '{print $4}' | grep -Eq "^(0\\.0\\.0\\.0|\\[::\\]):$port$"; then
    echo "port $port is exposed publicly" >&2
    exit 1
  fi
done

python3 - <<'PY'
import sqlite3
connection=sqlite3.connect('file:/var/lib/mimihome/pocketbase/data.db?mode=ro', uri=True)
columns={row[1] for row in connection.execute('PRAGMA table_info(listing_comments)')}
assert {'dueAt','sourceExpression','externalId','reminderStatus'} <= columns
connection.close()
PY
curl -fsS --max-time 10 http://127.0.0.1:8090/api/health | jq -e '.code == 200' >/dev/null || diagnose
curl -fsS --max-time 10 http://127.0.0.1:8091/health | jq -e '.ok == true' >/dev/null || diagnose
# The shared chat catalog is owner-authenticated. Keep the transient PB token in
# process memory only, never shell variables/argv/logs; compatible with the old API.
python3 - <<'PY_MODELS'
import json
import urllib.request

try:
    with urllib.request.urlopen('http://127.0.0.1:8091/api/dev-session', timeout=20) as response:
        session = json.load(response)
    token = session.get('token')
    assert isinstance(token, str) and len(token) > 20
    request = urllib.request.Request('http://127.0.0.1:8091/api/models', headers={'Authorization': 'Bearer ' + token})
    with urllib.request.urlopen(request, timeout=20) as response:
        catalog = json.load(response)
    assert catalog.get('provider') == 'pi'
    models = catalog.get('models')
    assert isinstance(models, list) and 0 < len(models) <= 1000
    assert any(isinstance(model, dict) and model.get('selectable', True) is True for model in models)
except Exception:
    raise SystemExit('Authenticated assistant model healthcheck failed; sensitive details suppressed.') from None
PY_MODELS
[[ -f /run/mimihome/auth.json && ! -L /run/mimihome/auth.json ]]
[[ "$(stat -c '%U:%G:%a' /run/mimihome/auth.json)" == mimihome:mimihome:600 ]]
python3 - <<'PY'
import json
from pathlib import Path
assert json.loads(Path('/run/mimihome/auth.json').read_text()) == {}
PY
curl -fsS --max-time 10 -H 'Host: host.tailnet.example' http://127.0.0.1:5173/ | grep -Fq '<div id="root"></div>' || diagnose
curl -fsS --max-time 10 -H 'Host: host.tailnet.example' http://127.0.0.1:5173/api/health | jq -e '.code == 200' >/dev/null || diagnose
curl -fsS --max-time 10 -H 'Host: host.tailnet.example' http://127.0.0.1:5173/api/dev-session \
  | jq -e '.token | type == "string" and length > 20' >/dev/null || diagnose
vite_client="$(curl -fsS --max-time 10 -H 'Host: host.tailnet.example' http://127.0.0.1:5173/@vite/client)" || diagnose
grep -Fq 'host.tailnet.example' <<<"$vite_client" || diagnose
grep -Fq 'wss' <<<"$vite_client" || diagnose

grep -Fq "'/api': pocketbaseUrl" "$SOURCE/vite.config.ts"
grep -Fq 'GRIDFLOW_POCKETBASE_URL' "$SOURCE/assistant/app.ts"
if grep -Eq 'pocketbase-migrate|pb:migrate|--automigrate=true' "$SOURCE/process-compose.yaml"; then
  echo 'runtime startup contains an implicit PocketBase migration' >&2
  exit 1
fi
pgrep -u mimihome -f 'process-compose.*process-compose.yaml' >/dev/null || diagnose
pgrep -u mimihome -f 'pocketbase serve' >/dev/null || diagnose
pgrep -u mimihome -f 'assistant/server.ts' >/dev/null || diagnose
pgrep -u mimihome -f 'vite' >/dev/null || diagnose

printf 'Mimihome live runtime check passed: transparent PocketBase session, healthy loopback listeners, pinned tools, isolated state and no implicit migration.\n'
