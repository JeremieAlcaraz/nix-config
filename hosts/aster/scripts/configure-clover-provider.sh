#!/usr/bin/env bash
set -euo pipefail

ASTER_CTID="${ASTER_CTID:-112}"
PROXMOX_NODE="${ASTER_PROXMOX_NODE:-crocus}"
CLOVER_CTID="${CLOVER_CTID:-115}"
HARNESS_DIR="${ASTER_PI_HARNESS_DIR:-/srv/pi-worker/runtime/agents/harness/pi}"
KEY_PATH="${ASTER_CLOVER_KEY_PATH:-/etc/pi-worker/clover-api-key}"
RUN_ID="${ASTER_RUN_ID:-github-stars-20260526-160627}"
CLOVER_URL="${ASTER_CLOVER_URL:-https://host.tailnet.example/v1}"
CLOVER_MODEL="${ASTER_CLOVER_MODEL:-gpt-5.3-codex-spark}"

log() { printf '[aster-clover] %s\n' "$*"; }
fail() { printf '[aster-clover] ERROR: %s\n' "$*" >&2; exit 1; }

resolve_clover_key() {
  if [[ -n "${CLOVER_API_KEY:-}" ]]; then
    printf '%s' "${CLOVER_API_KEY}"
    return 0
  fi
  ssh "${PROXMOX_NODE}" "pct exec ${CLOVER_CTID} -- python3 - <<'PY'
from pathlib import Path
import re, sys
text = Path('/etc/cliproxyapi/config.yaml').read_text()
match = re.search(r'cpa_[A-Za-z0-9_-]+', text)
if not match:
    sys.exit('CLOVER_API_KEY not found in /etc/cliproxyapi/config.yaml')
print(match.group(0))
PY"
}

log "resolving Clover API key from CT ${CLOVER_CTID} without printing it"
clover_key="$(resolve_clover_key | tr -d '\r\n')"
[[ "${clover_key}" == cpa_* ]] || fail "resolved Clover API key has unexpected format"

log "installing Clover key and Pi provider config on Aster CT ${ASTER_CTID}"
printf '%s' "${clover_key}" | ssh "${PROXMOX_NODE}" "pct exec ${ASTER_CTID} -- sh -lc 'umask 077; cat >${KEY_PATH}'"

ssh "${PROXMOX_NODE}" "pct exec ${ASTER_CTID} -- env HARNESS_DIR='${HARNESS_DIR}' KEY_PATH='${KEY_PATH}' RUN_ID='${RUN_ID}' CLOVER_URL='${CLOVER_URL}' CLOVER_MODEL='${CLOVER_MODEL}' python3 - <<'PY'
import json, os
from pathlib import Path

harness = Path(os.environ['HARNESS_DIR'])
key_path = os.environ['KEY_PATH']
run_id = os.environ['RUN_ID']
clover_url = os.environ['CLOVER_URL']
clover_model = os.environ['CLOVER_MODEL']

models_path = harness / 'models.json'
models = json.loads(models_path.read_text()) if models_path.exists() else {'providers': {}}
providers = models.setdefault('providers', {})
providers['clover'] = {
    'baseUrl': clover_url,
    'api': 'openai-responses',
    'apiKey': f'!cat {key_path}',
    'models': [{
        'id': clover_model,
        'name': f'{clover_model} via Clover',
        'reasoning': True,
        'input': ['text'],
        'contextWindow': 272000,
        'maxTokens': 128000,
    }],
}
models_path.write_text(json.dumps(models, indent=2) + '\n')

settings_path = harness / 'settings.json'
settings = json.loads(settings_path.read_text()) if settings_path.exists() else {}
enabled = settings.setdefault('enabledModels', [])
model_ref = f'clover/{clover_model}'
if model_ref not in enabled:
    enabled.insert(0, model_ref)
settings['defaultProvider'] = 'clover'
settings['defaultModel'] = clover_model
settings_path.write_text(json.dumps(settings, indent=2) + '\n')

run_env = Path('/srv/pi-worker/runs') / run_id / '.env'
if run_env.exists():
    lines = [line for line in run_env.read_text().splitlines() if not line.startswith('PI_ENRICH_MODEL=')]
    lines.append(f'PI_ENRICH_MODEL={model_ref}')
    run_env.write_text('\n'.join(lines) + '\n')
PY"

ssh "${PROXMOX_NODE}" "pct exec ${ASTER_CTID} -- sh -lc 'chmod 600 ${KEY_PATH} ${HARNESS_DIR}/models.json ${HARNESS_DIR}/settings.json; PI_CODING_AGENT_DIR=${HARNESS_DIR} PATH=/opt/pi:/opt/node-v22.19.0-linux-x64:\$PATH pi --list-models clover >/dev/null'"

log "OK: Aster Pi runtime now exposes clover/${CLOVER_MODEL}"
