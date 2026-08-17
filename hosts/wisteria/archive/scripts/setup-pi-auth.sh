#!/usr/bin/env bash
# Wire Pi provider credentials into the pi worker's microVM via bind-mount
# (TASK-PIIII-006/007 decision: bind-mount, not env: in config.yaml — that
# path is confirmed non-functional, see hosts/wisteria/secrets/README.md).
#
# The pi worker is deploy:bundle. Its /workspace inside the microVM is a
# virtiofs share of the worker's OWN bundle directory on the host —
# /root/.iii/workers-bundle/pi/ — confirmed from the running iii-worker
# process's `--mount` argument (`iii worker exec pi -- env` shows
# III_VIRTIOFS_MOUNTS=virtiofs_0=/workspace). It is NOT
# /root/.iii/managed/pi/workspace/, despite that directory's name.
#
# Two upstream quirks in iii-hq/workers' pi worker (confirmed by reading
# github.com/iii-hq/workers/blob/main/pi/src/session.ts):
#   1. `AuthStorage.create(agentDir)` passes the configured `agent_dir`
#      straight through as the auth.json FILE path, not a directory to
#      join("auth.json") onto. So agent_dir must be set to the exact file
#      path (".../auth.json"), not its containing directory.
#   2. `ModelRegistry.create(authStorage)` is called with no models.json
#      path at all — it always falls back to PI_CODING_AGENT_DIR/~/.pi/agent,
#      which the microVM never has. Providers that pi-ai ships built in
#      (confirmed: minimax) still resolve; providers that need a custom
#      models.json entry cannot be added this way.
#
# `iii worker restart` re-seeds the engine-side config from the worker's OWN
# ./config.yaml (relative to its /workspace cwd) on every boot, discarding
# any prior `configuration::set` call. So the fix must be written into
# workers-bundle/pi/config.yaml itself to survive restarts, not applied only
# via the live configuration API.
set -euo pipefail
MODE="${1:-dry-run}"
case "$MODE" in dry-run|apply) ;; *) echo "Usage: setup-pi-auth.sh [dry-run|apply]" >&2; exit 2 ;; esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
CT_HOST="host.tailnet.example"
BUNDLE_DIR="/root/.iii/workers-bundle/pi"
CONFIG="/opt/daisy-apps/iiiobservability/config.yaml"

if [[ "$MODE" == dry-run ]]; then
  cat <<EOF
DRY RUN: would wire Pi provider credentials into the pi worker on ${CT_HOST}
  - decrypt hosts/wisteria/secrets/wisteria.yaml (pi.minimax_api_key, pi.openai_codex_oauth_*)
  - write ${BUNDLE_DIR}/{auth.json,config.yaml} (mode 0600) via tailscale ssh
  - iii worker restart pi (config.yaml seed only takes effect on boot)
No SSH connection was opened and no secret was decrypted or transferred.
EOF
  exit 0
fi

secrets_json="$(sops -d --output-type json "$ROOT/hosts/wisteria/secrets/wisteria.yaml")"

workdir="$(mktemp -d)"
trap 'rm -rf "$workdir"' EXIT
umask 077

python3 -c "
import json, sys
secrets = json.loads(sys.argv[1])
pi = secrets['pi']

auth = {}
if pi.get('minimax_api_key'):
    auth['minimax'] = {'type': 'api_key', 'key': pi['minimax_api_key']}
if pi.get('openai_codex_oauth_access'):
    auth['openai-codex'] = {
        'type': 'oauth',
        'access': pi['openai_codex_oauth_access'],
        'refresh': pi['openai_codex_oauth_refresh'],
        'expires': pi['openai_codex_oauth_expires'],
        'accountId': pi['openai_codex_oauth_account_id'],
    }

with open(sys.argv[2] + '/auth.json', 'w') as f:
    json.dump(auth, f, indent=2)
" "$secrets_json" "$workdir"

cat >"$workdir/config.yaml" <<'SEED'
engine_url: ws://127.0.0.1:49134
defaults:
  model: ""
  thinking_level: medium
  cwd: /workspace
  tools: []
  agent_dir: /workspace/auth.json
events_stream: agent::events
raw_events_stream: pi::events
iii_context: true
SEED

for f in auth.json config.yaml; do
  tailscale ssh "root@${CT_HOST}" \
    "umask 077; tmp=\$(mktemp '${BUNDLE_DIR}/.${f}.XXXXXX'); trap 'rm -f \"\$tmp\"' EXIT; cat >\"\$tmp\"; test -s \"\$tmp\"; chmod 0600 \"\$tmp\"; mv -f \"\$tmp\" '${BUNDLE_DIR}/${f}'; trap - EXIT" \
    <"$workdir/$f"
done

tailscale ssh "root@${CT_HOST}" "/root/.local/bin/iii --config '${CONFIG}' worker restart pi"

echo "Pi auth wired into ${CT_HOST}:${BUNDLE_DIR} (auth.json + config.yaml seed)"
