#!/usr/bin/env bash
set -euo pipefail

HOST="${PI_TELEGRAM_HOST:-anemone}"
CLOVER_CTID="${CLOVER_CTID:-115}"
PROXMOX_NODE="${PROXMOX_NODE:-crocus}"
CLOVER_URL="${CLOVER_URL:-https://host.tailnet.example/v1}"
CLOVER_MODEL="${CLOVER_MODEL:-gpt-5.6-luna}"
KEY_PATH="/etc/pi-telegram-channel/clover-api-key"
AGENT_DIR="/var/lib/pi-telegram-channel/isolated/mimifit/agent"

log() { printf '[pi-telegram-clover] %s\n' "$*"; }
fail() { printf '[pi-telegram-clover] ERROR: %s\n' "$*" >&2; exit 1; }

[[ "$HOST" =~ ^[a-z][a-z0-9-]*$ ]] || fail "invalid host"
[[ "$CLOVER_MODEL" =~ ^[A-Za-z0-9._-]+$ ]] || fail "invalid Clover model"

log "resolving Clover API key from CT $CLOVER_CTID without printing it"
if [[ -n "${CLOVER_API_KEY:-}" ]]; then
  clover_key="$CLOVER_API_KEY"
else
  # The nested Python expression intentionally runs inside Clover's CT.
  # shellcheck disable=SC2029
  clover_key="$(ssh "$PROXMOX_NODE" "pct exec '$CLOVER_CTID' -- python3 -c 'import re; print(re.search(r\"cpa_[A-Za-z0-9_-]+\", open(\"/etc/cliproxyapi/config.yaml\").read()).group(0))'")"
fi
clover_key="$(printf '%s' "$clover_key" | tr -d '\r\n')"
[[ "$clover_key" == cpa_* ]] || fail "resolved Clover key has unexpected format"

log "installing Clover key atomically on $HOST"
printf '%s' "$clover_key" | tailscale ssh "root@$HOST" "set -euo pipefail; install -d -o root -g pi-telegram-channel -m 0750 /etc/pi-telegram-channel; tmp=\$(mktemp /etc/pi-telegram-channel/.clover-api-key.XXXXXX); trap 'rm -f \"\$tmp\"' EXIT; cat >\"\$tmp\"; chown root:pi-telegram-channel \"\$tmp\"; chmod 0640 \"\$tmp\"; mv -f \"\$tmp\" '$KEY_PATH'; trap - EXIT"
unset clover_key

log "configuring isolated MimiFit provider"
tailscale ssh "root@$HOST" "CLOVER_URL='$CLOVER_URL' CLOVER_MODEL='$CLOVER_MODEL' KEY_PATH='$KEY_PATH' AGENT_DIR='$AGENT_DIR' python3 - <<'PY'
import json
import os
from pathlib import Path

agent = Path(os.environ['AGENT_DIR'])
agent.mkdir(mode=0o700, parents=True, exist_ok=True)
models_path = agent / 'models.json'
models = json.loads(models_path.read_text()) if models_path.exists() else {'providers': {}}
providers = models.setdefault('providers', {})
model = os.environ['CLOVER_MODEL']
providers['clover'] = {
    'baseUrl': os.environ['CLOVER_URL'],
    'api': 'openai-responses',
    'apiKey': '!cat ' + os.environ['KEY_PATH'],
    'models': [{
        'id': model,
        'name': model + ' via Clover',
        'reasoning': True,
        'input': ['text'],
        'contextWindow': 272000,
        'maxTokens': 128000,
    }],
}
models_path.write_text(json.dumps(models, indent=2) + '\\n')
settings_path = agent / 'settings.json'
settings = json.loads(settings_path.read_text()) if settings_path.exists() else {}
enabled = settings.setdefault('enabledModels', [])
model_ref = 'clover/' + model
enabled[:] = [value for value in enabled if not (isinstance(value, str) and value.startswith('clover/'))]
enabled.insert(0, model_ref)
settings['defaultProvider'] = 'clover'
settings['defaultModel'] = model
settings_path.write_text(json.dumps(settings, indent=2) + '\\n')
for path in (models_path, settings_path):
    path.chmod(0o600)
PY
"
tailscale ssh "root@$HOST" "chown pi-telegram-channel:pi-telegram-channel '$AGENT_DIR/models.json' '$AGENT_DIR/settings.json'"
remote_url=$(printf '%q' "$CLOVER_URL")
remote_model=$(printf '%q' "$CLOVER_MODEL")
remote_key_path=$(printf '%q' "$KEY_PATH")
tailscale ssh "root@$HOST" "CLOVER_URL=$remote_url CLOVER_MODEL=$remote_model KEY_PATH=$remote_key_path bash -s" <<'REMOTE'
set -euo pipefail
test -s "$KEY_PATH"
test "$(stat -c %a "$KEY_PATH")" = 640
key="$(cat "$KEY_PATH")"
models="$(printf 'header = "Authorization: Bearer %s"\n' "$key" | curl -fsS --config - --max-time 20 "$CLOVER_URL/models")"
jq -e --arg model "$CLOVER_MODEL" '.data | map(.id) | index($model)' <<<"$models" >/dev/null
payload="$(jq -nc --arg model "$CLOVER_MODEL" '{model:$model,input:"Reply only OK.",max_output_tokens:16}')"
response="$(printf 'header = "Authorization: Bearer %s"\nheader = "Content-Type: application/json"\n' "$key" | curl -fsS --config - --max-time 60 -d "$payload" "$CLOVER_URL/responses")"
unset key
jq -e '.status == "completed" and .error == null' <<<"$response" >/dev/null
REMOTE
log "OK: MimiFit isolated worker configured for clover/$CLOVER_MODEL"
