#!/usr/bin/env bash
# diagnose deliberately defaults to exit 1; only the ERR trap passes its status.
# shellcheck disable=SC2120,SC2119
set -euo pipefail

SERVICE=mimijob.service
SOURCE=/srv/mimijob/repo
INSTALL=/opt/infra/mimijob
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
[[ -f "$SOURCE/.MIMIJOB_MUTAGEN_MIRROR" ]]
[[ "$(stat -c '%U:%G:%a' "$SOURCE/.MIMIJOB_MUTAGEN_MIRROR")" == root:mimijob:444 ]]
[[ -d "$SOURCE/node_modules" && ! -L "$SOURCE/node_modules" ]]
[[ -z "$(find "$SOURCE/node_modules" -mindepth 1 -print -quit)" ]]
grep -Fq 'BindPaths=/var/cache/mimijob/deps-workspace/node_modules:/srv/mimijob/repo/node_modules' /etc/systemd/system/mimijob.service
[[ -d /var/lib/mimijob/pocketbase && ! -L /var/lib/mimijob/pocketbase ]]
[[ -d /var/lib/mimijob/agent && ! -L /var/lib/mimijob/agent ]]
[[ "$(stat -c '%U:%G:%a' /var/lib/mimijob/agent)" == mimijob:mimijob:700 ]]
[[ ! -e /var/lib/mimijob/agent/auth.json ]]
if [[ -e /run/mimijob/auth.json ]]; then
  [[ -f /run/mimijob/auth.json && ! -L /run/mimijob/auth.json ]]
  [[ "$(stat -c '%U:%G' /run/mimijob/auth.json)" == mimijob:mimijob ]]
fi
for credential in model-api-key bootstrap-email bootstrap-password; do
  [[ "$(stat -c '%U:%G:%a' "/etc/mimijob/$credential")" == root:root:600 ]]
done
for file in models.json settings.json; do
  [[ "$(stat -c '%U:%G:%a' "/var/lib/mimijob/agent/$file")" == mimijob:mimijob:600 ]]
done
grep -Fq '!cat /run/credentials/mimijob.service/model-api-key' /var/lib/mimijob/agent/models.json
grep -Fqx 'LoadCredential=model-api-key:/etc/mimijob/model-api-key' /etc/systemd/system/mimijob.service
grep -Fqx 'LoadCredential=bootstrap-email:/etc/mimijob/bootstrap-email' /etc/systemd/system/mimijob.service
grep -Fqx 'LoadCredential=bootstrap-password:/etc/mimijob/bootstrap-password' /etc/systemd/system/mimijob.service
grep -Fxq 'MIMIJOB_PB_SERVE_MIGRATIONS_DIR=/var/lib/mimijob/runtime-migrations' /etc/mimijob/runtime.env
grep -Fxq 'GRIDFLOW_AUTH_MODE=local' /etc/mimijob/runtime.env
grep -Fxq 'GRIDFLOW_BOOTSTRAP_EMAIL_FILE=/run/credentials/mimijob.service/bootstrap-email' /etc/mimijob/runtime.env
grep -Fxq 'GRIDFLOW_BOOTSTRAP_PASSWORD_FILE=/run/credentials/mimijob.service/bootstrap-password' /etc/mimijob/runtime.env
grep -Fxq 'GRIDFLOW_PI_AUTH_PATH=/run/mimijob/auth.json' /etc/mimijob/runtime.env
[[ -d /var/lib/mimijob/runtime-migrations ]]
[[ -z "$(find /var/lib/mimijob/runtime-migrations -mindepth 1 -print -quit)" ]]
if grep -Eq '^MIMIJOB_(MIGRATION_APPROVED|PB_MIGRATIONS_DIR)=' /etc/mimijob/runtime.env; then
  echo 'long-running runtime must not carry migration authorization' >&2
  exit 1
fi
if systemctl show "$SERVICE" -p Environment --value | grep -Eq 'CLOVER_API_KEY|model-api-key=|GRIDFLOW_BOOTSTRAP_(EMAIL|PASSWORD)='; then
  echo 'runtime credential leaked into the service environment' >&2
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

for port in 5174 8092 8093; do
  ss -ltnH "( sport = :$port )" | grep -Fq "127.0.0.1:$port" || diagnose
  if ss -ltnH "( sport = :$port )" | awk '{print $4}' | grep -Eq "^(0\\.0\\.0\\.0|\\[::\\]):$port$"; then
    echo "port $port is exposed publicly" >&2
    exit 1
  fi
done
if ss -ltnH '( sport = :8080 )' | grep -q .; then
  echo 'Process Compose API must remain disabled' >&2
  exit 1
fi

curl -fsS --max-time 10 http://127.0.0.1:8092/api/health | jq -e '.code == 200' >/dev/null || diagnose
curl -fsS --max-time 10 http://127.0.0.1:8093/health | jq -e '.ok == true and .runtime == "pi"' >/dev/null || diagnose
curl -fsS --max-time 10 -H 'Host: host.tailnet.example' http://127.0.0.1:5174/ | grep -Fq '<div id="root"></div>' || diagnose
curl -fsS --max-time 10 -H 'Host: host.tailnet.example' http://127.0.0.1:5174/api/health | jq -e '.code == 200' >/dev/null || diagnose
curl -fsS --max-time 10 -H 'Host: host.tailnet.example' http://127.0.0.1:5174/api/dev-session \
  | jq -e '.token | type == "string" and length > 20' >/dev/null || diagnose
direct_status="$(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' http://127.0.0.1:8093/api/models)"
proxy_status="$(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' -H 'Host: host.tailnet.example' http://127.0.0.1:5174/api/models)"
[[ "$direct_status" == "$proxy_status" && "$proxy_status" != 000 ]] || diagnose
vite_client="$(curl -fsS --max-time 10 -H 'Host: host.tailnet.example' http://127.0.0.1:5174/@vite/client)" || diagnose
grep -Fq 'host.tailnet.example' <<<"$vite_client" || diagnose
grep -Fq 'wss' <<<"$vite_client" || diagnose

grep -Fq "'/api': pocketbaseUrl" "$SOURCE/vite.config.ts"
grep -Fq 'GRIDFLOW_POCKETBASE_URL' "$SOURCE/assistant/app.ts"
if grep -Eq 'pocketbase-migrate|pb:migrate|--automigrate=true|superuser upsert' "$SOURCE/process-compose.yaml"; then
  echo 'runtime startup contains an implicit PocketBase mutation' >&2
  exit 1
fi
pgrep -u mimijob -f 'process-compose.*process-compose.yaml' >/dev/null || diagnose
pgrep -u mimijob -f 'pocketbase serve' >/dev/null || diagnose
pgrep -u mimijob -f 'assistant/server.ts' >/dev/null || diagnose
pgrep -u mimijob -f 'vite' >/dev/null || diagnose

printf 'Mimijob live runtime check passed: transparent PocketBase session, healthy same-origin loopback services, pinned tools, isolated state and no implicit migration.\n'
