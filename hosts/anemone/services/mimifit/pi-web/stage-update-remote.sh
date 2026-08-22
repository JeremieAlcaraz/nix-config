#!/usr/bin/env bash
set -euo pipefail

service="${SERVICE:-mimifit-pi-web.service}"
base="${MIMIFIT_PI_WEB_BASE:-/opt/mimifit-pi-web}"
agent_dir="${MIMIFIT_PI_WEB_AGENT_DIR:-/var/lib/mimifit-pi-web/agent}"
health_url="${MIMIFIT_PI_WEB_HEALTH_URL:-http://127.0.0.1:8093/health}"
remote_archive="${REMOTE_ARCHIVE:?REMOTE_ARCHIVE is required}"
rid="${RID:?RID is required}"
source_ref="${SOURCE_REF:?SOURCE_REF is required}"
node_version="${NODE_VERSION:?NODE_VERSION is required}"
node_sha="${NODE_SHA:?NODE_SHA is required}"
clover_url="${CLOVER_URL:?CLOVER_URL is required}"
clover_model="${CLOVER_MODEL:?CLOVER_MODEL is required}"
release_root="$base/releases"
target="$release_root/$rid"
staged="$base/.staged-update"
staged_root="$base/.staged-updates"
rollback="$base/.update-rollback"

[[ ! -e "$rollback" ]] || { echo "refusing Pi Web stage: an update rollback is armed" >&2; exit 75; }
systemctl is-active --quiet "$service"
pb_pid="$(systemctl show -p MainPID --value mimifit-pocketbase.service)"
pi_pid="$(systemctl show -p MainPID --value "$service")"
telegram_pid="$(systemctl show -p MainPID --value pi-telegram-channel.service)"
web_pid="$(systemctl show -p MainPID --value caddy.service)"
[[ "$pb_pid" =~ ^[1-9][0-9]*$ && "$pi_pid" =~ ^[1-9][0-9]*$ && "$telegram_pid" =~ ^[1-9][0-9]*$ && "$web_pid" =~ ^[1-9][0-9]*$ ]]
[[ -s /etc/pi-telegram-channel/clover-api-key ]]
current="$(readlink -f "$base/current")"
[[ "$current" == "$release_root/"* && -d "$current" ]]
install -d -o root -g root -m 0755 "$base" "$release_root" "$staged_root"
unpack="$(mktemp -d "$base/.stage.XXXXXX")"
next_staged="$(mktemp -d "$staged_root/.stage.XXXXXX")"
cleanup() { rm -rf "$unpack" "$next_staged"; rm -f "$remote_archive"; }
trap cleanup EXIT
tar -xzf "$remote_archive" -C "$unpack"
candidate="$unpack/release"
[[ -x "$candidate/node/bin/node" ]]
[[ "$("$candidate/node/bin/node" --version)" == "v$node_version" ]]
grep -qx "$source_ref" "$candidate/SOURCE_REF"
grep -qx "$node_sha" "$candidate/NODE_ARCHIVE_SHA256"
grep -qx "$rid" "$candidate/RELEASE_ID"
[[ -f "$candidate/product/apps/assistants/pi-web/dist/src/server.js" ]]
[[ -f "$candidate/product/.pi/extensions/mimifit/index.ts" ]]
[[ ! -e "$candidate/product/.pi/extensions/mimifit-assistant" ]]
if [[ ! -d "$target" ]]; then
  chown -R root:root "$candidate"
  find "$candidate" -type d -exec chmod 0755 {} +
  find "$candidate" -type f -exec chmod 0644 {} +
  chmod 0755 "$candidate/preflight.sh"
  find "$candidate/node/bin" -type f -exec chmod 0755 {} +
  mv "$candidate" "$target"
else
  grep -qx "$source_ref" "$target/SOURCE_REF"
fi

printf '%s\n' "$target" >"$next_staged/release"
install -m 0600 "$unpack/runtime.env" "$next_staged/runtime.env"
install -m 0600 "$unpack/$service" "$next_staged/$service"
CLOVER_URL="$clover_url" CLOVER_MODEL="$clover_model" STAGED="$next_staged" python3 - <<'PY'
import json, os
from pathlib import Path
staged = Path(os.environ['STAGED'])
model = os.environ['CLOVER_MODEL']
models = {'providers': {'clover': {
  'baseUrl': os.environ['CLOVER_URL'],
  'api': 'openai-responses',
  'apiKey': '!cat /run/credentials/mimifit-pi-web.service/clover-api-key',
  'models': [{'id': model, 'name': model + ' via Clover', 'reasoning': True,
              'input': ['text'], 'contextWindow': 272000, 'maxTokens': 128000}],
}}}
settings = {'enabledModels': ['clover/' + model], 'defaultProvider': 'clover', 'defaultModel': model}
(staged / 'models.json').write_text(json.dumps(models, indent=2) + '\n')
(staged / 'settings.json').write_text(json.dumps(settings, indent=2) + '\n')
PY
chmod 0600 "$next_staged/models.json" "$next_staged/settings.json"
[[ -d "$agent_dir" && -f "$agent_dir/models.json" && -f "$agent_dir/settings.json" ]]
[[ "$(systemctl show -p MainPID --value mimifit-pocketbase.service)" == "$pb_pid" ]]
[[ "$(systemctl show -p MainPID --value "$service")" == "$pi_pid" ]]
[[ "$(systemctl show -p MainPID --value pi-telegram-channel.service)" == "$telegram_pid" ]]
[[ "$(systemctl show -p MainPID --value caddy.service)" == "$web_pid" ]]
curl -fsS http://127.0.0.1:8090/api/health >/dev/null
curl -fsS "$health_url" | jq -e '.runtime == "pi" and .canonicalWritesAllowed == false' >/dev/null

staged_target="$staged_root/$rid"
rm -rf "$staged_target"
mv -T "$next_staged" "$staged_target"
ln -sfn "$staged_target" "$base/.staged-update.new"
mv -Tf "$base/.staged-update.new" "$staged"
rm -rf "$unpack"
rm -f "$remote_archive"
trap - EXIT
