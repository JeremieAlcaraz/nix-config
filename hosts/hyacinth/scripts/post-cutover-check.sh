#!/usr/bin/env bash
# Read-only Hermes health evidence for production Hyacinth (CT 136, ~/.hermes layout since infra#901).
# No messages, model inference, restarts or callback mutations; prints booleans/states only, never values.
set -euo pipefail
umask 077
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CTID="${HYACINTH_CTID:-136}"
[[ "$CTID" =~ ^[0-9]+$ ]] || { echo "invalid HYACINTH_CTID" >&2; exit 2; }
PIN=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["commit"])' "$HERE/../services/hermes-gateway/release.json")
[[ "$PIN" =~ ^[0-9a-f]{40}$ ]] || { echo "invalid release pin" >&2; exit 2; }
ssh -o BatchMode=yes -o ConnectTimeout=10 crocus \
  "pct exec $CTID -- /root/c/hermes-agent/venv/bin/python - $PIN" <<'PY'
from contextlib import closing
import json
from pathlib import Path
import sqlite3
import subprocess
import sys
import urllib.request
from dotenv import dotenv_values
from ruamel.yaml import YAML

pin = sys.argv[1]
home = Path('/root/.hermes')
state = json.loads((home / 'gateway_state.json').read_text())
pid = int(subprocess.check_output(['systemctl', 'show', 'hermes-gateway.service', '-p', 'MainPID', '--value']))
platforms = {name: {'state': entry.get('state'), 'current_writer': entry.get('writer_pid') == pid}
             for name, entry in (state.get('platforms') or {}).items()}
integrity = {}
for path in sorted(home.glob('*.db')):
    with closing(sqlite3.connect(f'file:{path}?mode=ro', uri=True)) as db:
        integrity[path.name] = db.execute('pragma integrity_check').fetchone()[0] == 'ok'
model = ((YAML(typ='safe').load((home / 'config.yaml').read_text()) or {}).get('model') or {}).get('default')
key = dotenv_values(home / '.env').get('CLOVER_API_KEY')
clover = {'key_present': bool(key), 'probe': 'GET /v1/models only; no inference'}
if key:
    try:
        request = urllib.request.Request('https://host.tailnet.example/v1/models',
                                         headers={'Authorization': 'Bearer ' + key})
        with urllib.request.urlopen(request, timeout=15) as response:
            payload = json.loads(response.read())
            clover['http_status'] = response.status
            clover['configured_model_listed'] = any(item.get('id') == model for item in payload.get('data', []))
    except Exception as exc:
        clover['error_type'] = type(exc).__name__  # Never print body/headers/exception text.
source = Path('/root/c/hermes-agent').resolve()
print(json.dumps({'gateway_pid_current': state.get('pid') == pid, 'active_agents': state.get('active_agents'),
                  'source_matches_release_pin': source.name == pin,
                  'release_dir': str(source.parent), 'platforms': platforms,
                  'database_integrities': integrity, 'configured_model': model, 'clover': clover}))
PY
