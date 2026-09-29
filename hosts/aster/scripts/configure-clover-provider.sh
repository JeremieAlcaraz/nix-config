#!/usr/bin/env bash
set -euo pipefail

ASTER_CTID="${ASTER_CTID:-112}"
PROXMOX_NODE="${ASTER_PROXMOX_NODE:-crocus}"
CLOVER_CTID="${CLOVER_CTID:-115}"
HARNESS_DIR="${ASTER_PI_HARNESS_DIR:-/srv/pi-worker/runtime/agents/harness/pi}"
KEY_PATH="${ASTER_CLOVER_KEY_PATH:-/etc/pi-worker/clover-api-key}"
RUN_ID="${ASTER_RUN_ID:-github-stars-20260526-160627}"
CLOVER_URL="${ASTER_CLOVER_URL:-https://host.tailnet.example/v1}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODEL_HELPER_SRC="${SCRIPT_DIR}/aster-model-catalog.py"
MODEL_HELPER="/usr/local/libexec/aster-model-catalog"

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

[[ -f "${MODEL_HELPER_SRC}" ]] || fail "model helper missing: ${MODEL_HELPER_SRC}"

if ssh "${PROXMOX_NODE}" "pct exec ${ASTER_CTID} -- tmux has-session -t 'aster-${RUN_ID}'" 2>/dev/null; then
  fail "Aster worker ${RUN_ID} is running; stop it before changing provider/model configuration"
fi

log "installing Clover key and model helper on Aster CT ${ASTER_CTID}"
printf '%s' "${clover_key}" | ssh "${PROXMOX_NODE}" "pct exec ${ASTER_CTID} -- sh -lc 'umask 077; cat >${KEY_PATH}'"
ssh "${PROXMOX_NODE}" "pct exec ${ASTER_CTID} -- install -d -m 0755 /usr/local/libexec"
ssh "${PROXMOX_NODE}" "pct exec ${ASTER_CTID} -- sh -lc 'umask 022; cat >${MODEL_HELPER}; chmod 0755 ${MODEL_HELPER}'" <"${MODEL_HELPER_SRC}"

log "discovering Clover models and converging the active stars run"
result="$(ssh "${PROXMOX_NODE}" "pct exec ${ASTER_CTID} -- env ASTER_CLOVER_URL='${CLOVER_URL}' ASTER_CLOVER_KEY_PATH='${KEY_PATH}' ASTER_PI_HARNESS_DIR='${HARNESS_DIR}' ${MODEL_HELPER} bootstrap --run-dir '/srv/pi-worker/runs/${RUN_ID}'")"
selected_model="$(printf '%s' "${result}" | python3 -c 'import json,sys; print(json.load(sys.stdin)["selectedModel"])')"

ssh "${PROXMOX_NODE}" "pct exec ${ASTER_CTID} -- sh -lc 'chmod 600 ${KEY_PATH} ${HARNESS_DIR}/models.json ${HARNESS_DIR}/settings.json /srv/pi-worker/runs/${RUN_ID}/.env; PI_CODING_AGENT_DIR=${HARNESS_DIR} PATH=/opt/pi:/opt/node-v22.19.0-linux-x64:\$PATH pi --list-models clover >/dev/null'"

log "OK: Aster Pi runtime selected ${selected_model}"
