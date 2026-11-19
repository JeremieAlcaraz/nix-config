#!/usr/bin/env bash
# Read-only post-cutover evidence; no messages, model inference or callback mutations.
set -euo pipefail
umask 077
ssh -o BatchMode=yes -o ConnectTimeout=10 crocus \
  'pct exec 136 -- /root/c/hermes-agent/venv/bin/python -' <<'PY'
from contextlib import closing
import json
from pathlib import Path
import sqlite3
import subprocess
import urllib.request
from dotenv import dotenv_values

home = Path('/root/.local/state/hermes-runtime')
state = json.loads((home / 'gateway_state.json').read_text())
journal = json.loads(Path('/root/.local/state/hermes-upgrade-842/cutover.json').read_text())
pid = int(subprocess.check_output(['systemctl', 'show', 'hermes-gateway.service', '-p', 'MainPID', '--value']))
old_state = json.loads(Path('/root/.local/state/hermes-runtime.previous-842/gateway_state.json').read_text())
previous_platforms = sorted((old_state.get('platforms') or {}).keys())
platforms = {name: {'state': entry.get('state'), 'current_writer': entry.get('writer_pid') == pid}
             for name, entry in (state.get('platforms') or {}).items()}
integrity = {}
for path in sorted(home.glob('*.db')):
    with closing(sqlite3.connect(f'file:{path}?mode=ro', uri=True)) as db:
        integrity[path.name] = db.execute('pragma integrity_check').fetchone()[0] == 'ok'
values = dotenv_values(home / '.env')
key = values.get('CLOVER_API_KEY')
clover = {'key_present': bool(key), 'probe': 'GET /v1/models only; no inference'}
if key:
    try:
        request = urllib.request.Request('https://host.tailnet.example/v1/models',
                                         headers={'Authorization': 'Bearer ' + key})
        with urllib.request.urlopen(request, timeout=15) as response:
            payload = json.loads(response.read())
            clover['http_status'] = response.status
            clover['configured_model_listed'] = any(item.get('id') == 'gpt-5.6-luna' for item in payload.get('data', []))
    except Exception as exc:
        clover['error_type'] = type(exc).__name__  # Never print body/headers/exception text.
print(json.dumps({'cutover_phase': journal['phase'], 'snapshot_id': journal.get('snapshot_id'),
                  'original_history_counts': {name: value['count'] for name, value in journal['original_history'].items()},
                  'source_points_to_candidate': Path('/root/c/hermes-agent').resolve() == Path('/root/c/hermes-agent.releases') / journal['candidate_sha'],
                  'runtime_pid_current': state.get('pid') == pid, 'platforms': platforms,
                  'previous_platform_names': previous_platforms,
                  'new_platform_names': sorted(set(platforms) - set(previous_platforms)),
                  'database_integrities': integrity, 'clover': clover,
                  'old_source_preserved': Path('/root/c/hermes-agent.previous-842').is_dir(),
                  'old_runtime_preserved': Path('/root/.local/state/hermes-runtime.previous-842').is_dir()}))
PY
