#!/usr/bin/env python3
"""Start/stop/restart only a credential-free, loopback API gateway fixture."""
import argparse
import json
import os
import hashlib
import shutil
import sqlite3
from pathlib import Path
import socket
import subprocess
import time
import urllib.request

RUNNER = '''
import socket, sys, runpy, os, json
from pathlib import Path
exit_file = Path(os.environ['HERMES_HOME']) / 'fixture_exit.json'
real_exit = os._exit
def record_exit(code):
    exit_file.write_text(json.dumps({'code': code}))
    real_exit(code)
os._exit = record_exit
original = socket.socket.connect
def loopback_only(sock, address):
    if isinstance(address, tuple) and address[0] not in ('127.0.0.1', '::1', 'localhost'):
        raise RuntimeError('external TCP disabled in gateway fixture')
    return original(sock, address)
socket.socket.connect = loopback_only
socket.socket.connect_ex = lambda sock, address: (loopback_only(sock, address) or 0)
# Fixture startup must never refresh the host's installed production unit.
import hermes_cli.gateway
hermes_cli.gateway.refresh_systemd_unit_if_needed = lambda *args, **kwargs: None
sys.argv = ['hermes', 'gateway', 'run']
try:
    runpy.run_module('hermes_cli.main', run_name='__main__')
except SystemExit as exc:
    exit_file.write_text(json.dumps({'code': exc.code or 0}))
    raise
else:
    exit_file.write_text(json.dumps({'code': 0}))
'''


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, required=True)
    parser.add_argument('--python', type=Path, required=True)
    parser.add_argument('--home', type=Path, required=True)
    parser.add_argument('--database-snapshot', type=Path, required=True)
    parser.add_argument('--diagnose-history', action='store_true', help='Report row deltas without certifying history')
    parser.add_argument('--keep-history', action='store_true', help='Disable auto-prune/archive in the private fixture only')
    args = parser.parse_args()
    home = args.home.resolve()
    if not str(home).startswith('/var/tmp/hermes-upgrade-rehearsal.'):
        parser.error('home must be inside the private rehearsal root')
    home.mkdir(mode=0o700)
    snapshot = args.database_snapshot.resolve()
    if snapshot.parent != home.parent or snapshot.name != 'databases':
        parser.error('database snapshot must be inside the same private rehearsal root')
    columns = {}
    fingerprints = {}
    for name in ('state.db', 'kanban.db', 'verification_evidence.db', 'response_store.db'):
        shutil.copy2(snapshot / name, home / name)
    # Compare historical message columns, not schema additions or runtime bookkeeping.
    for table in ('sessions', 'messages'):
        with sqlite3.connect(snapshot / 'state.db') as db:
            columns[table] = ['id'] if table == 'sessions' else ['id', 'session_id', 'role', 'content']
            selected = ','.join('"' + col.replace('"', '""') + '"' for col in columns[table])
            rows = sorted((repr(row) for row in db.execute(f'SELECT {selected} FROM "{table}"')))
            fingerprints[table] = hashlib.sha256('\n'.join(rows).encode()).hexdigest()
    user = home / 'user'
    user.mkdir(mode=0o700)
    with socket.socket() as listener:
        listener.bind(('127.0.0.1', 0))
        port = listener.getsockname()[1]
    key = 'fixture-only-key-not-a-production-credential-842'
    config = {'model': {'provider': 'custom', 'default': 'fixture-model',
                        'base_url': 'http://127.0.0.1:9/v1'},
              'approvals': {'mode': 'manual', 'cron_mode': 'deny'},
              'kanban': {'dispatch_in_gateway': False},
              'curator': {'enabled': False}}
    if args.keep_history:
        config['sessions'] = {'auto_prune': False, 'auto_archive': False}
    (home / 'config.yaml').write_text(json.dumps(config))
    (home / 'config.yaml').chmod(0o600)
    unit = f'hermes-upgrade-842-fixture-{os.getpid()}'
    assert unit.startswith('hermes-upgrade-842-fixture-')
    production_before = subprocess.check_output(['systemctl', 'show', 'hermes-gateway.service', '-p', 'MainPID'])
    events = []
    try:
        for cycle in (1, 2):
            (home / 'fixture_exit.json').unlink(missing_ok=True)
            subprocess.run(['systemd-run', '--quiet', '--collect', '--unit', unit,
                            '-p', 'MemoryMax=256M', '-p', 'CPUQuota=50%', '-p', 'RuntimeMaxSec=90',
                            '-p', 'TimeoutStopSec=15', '--working-directory', str(args.source),
                            '/bin/sh', '-c',
                            'test -n "$INVOCATION_ID" || exit 2; exec env -i INVOCATION_ID="$INVOCATION_ID" "$@"',
                            'fixture-env', f'HOME={user}', f'HERMES_HOME={home}',
                            f'PATH={args.python.parent}:/usr/bin:/bin',
                            'API_SERVER_ENABLED=true', 'API_SERVER_HOST=127.0.0.1',
                            f'API_SERVER_PORT={port}', f'API_SERVER_KEY={key}',
                            'OPENAI_API_KEY=fixture-not-a-real-key',
                            'OPENAI_BASE_URL=http://127.0.0.1:9/v1',
                            str(args.python), '-c', RUNNER], check=True, timeout=10)
            deadline = time.monotonic() + 35
            while True:
                try:
                    request = urllib.request.Request(f'http://127.0.0.1:{port}/health',
                                                     headers={'Authorization': f'Bearer {key}'})
                    with urllib.request.urlopen(request, timeout=1) as response:
                        assert response.status == 200
                    state_file = home / 'gateway_state.json'
                    state = json.loads(state_file.read_text()) if state_file.exists() else {}
                    if state.get('gateway_state') != 'running':
                        raise RuntimeError('HTTP is up but gateway startup is not complete')
                    break
                except Exception:
                    if time.monotonic() > deadline:
                        raise RuntimeError('fixture health not ready; see its private journal')
                    time.sleep(0.5)
            fixture_pid = int(subprocess.check_output(
                ['systemctl', 'show', unit, '-p', 'MainPID', '--value'], text=True).strip())
            if fixture_pid <= 1 or unit + '.service' not in Path(f'/proc/{fixture_pid}/cgroup').read_text():
                raise RuntimeError('refuse planned stop: PID not owned by the fixture unit')
            # Use Hermes' real planned-stop protocol, scoped to this private HOME/PID.
            # Never invoke `hermes gateway stop`: it could select the installed production unit.
            subprocess.run(['env', '-i', f'HOME={user}', f'HERMES_HOME={home}',
                            f'PATH={args.python.parent}:/usr/bin:/bin', str(args.python), '-c',
                            'import sys; from gateway.status import write_planned_stop_marker; '
                            'assert write_planned_stop_marker(int(sys.argv[1]))', str(fixture_pid)],
                           cwd=args.source, check=True, timeout=10)
            stop = subprocess.run(['systemctl', 'stop', unit], timeout=20, capture_output=True)
            exit_record = json.loads((home / 'fixture_exit.json').read_text())
            # The marker watcher may already have stopped/collected the unit before systemctl.
            if stop.returncode != 0 and exit_record['code'] != 0:
                raise RuntimeError('fixture systemctl stop failed')
            if exit_record['code'] != 0:
                raise RuntimeError(f"fixture exit code {exit_record['code']}; shutdown not certified")
            events.append({'cycle': cycle, 'health': 200, 'gateway_state': 'running',
                           'stopped': True, 'exit_code': 0})
        assert subprocess.check_output(['systemctl', 'show', 'hermes-gateway.service', '-p', 'MainPID']) == production_before
        exact_match = True
        history_delta = {}
        for table in ('sessions', 'messages'):
            with sqlite3.connect(snapshot / 'state.db') as original, sqlite3.connect(home / 'state.db') as current:
                all_columns = [row[1] for row in original.execute(f'pragma table_info("{table}")')]
                selected = ','.join('"' + col.replace('"', '""') + '"' for col in all_columns)
                original_rows = {row[0]: row for row in original.execute(f'SELECT {selected} FROM "{table}"')}
                current_rows = {row[0]: row for row in current.execute(f'SELECT {selected} FROM "{table}"')}
                before_ids, after_ids = set(original_rows), set(current_rows)
                common = before_ids & after_ids
                changed_columns = {}
                modified = set()
                for index, column in enumerate(all_columns):
                    changed = {key for key in common if original_rows[key][index] != current_rows[key][index]}
                    if changed:
                        changed_columns[column] = len(changed)
                        modified.update(changed)
                core_indexes = [all_columns.index(col) for col in columns[table]]
                core_modified = sum(any(original_rows[key][index] != current_rows[key][index]
                                        for index in core_indexes) for key in common)
                history_delta[table] = {
                    'before': len(before_ids), 'after': len(after_ids),
                    'added': len(after_ids - before_ids), 'removed': len(before_ids - after_ids),
                    'modified_existing_rows': len(modified), 'changed_columns': changed_columns,
                    'modified_existing_identity_or_transcript_rows': core_modified,
                }
                exact_match = exact_match and before_ids == after_ids and core_modified == 0
        with sqlite3.connect(snapshot / 'state.db') as original, sqlite3.connect(home / 'state.db') as current:
            original_prompts = dict(original.execute('SELECT id, system_prompt FROM sessions'))
            resolved_prompts = dict(current.execute(
                'SELECT sessions.id, COALESCE(system_prompts.prompt, sessions.system_prompt) '
                'FROM sessions LEFT JOIN system_prompts ON sessions.system_prompt_hash = system_prompts.hash'))
            prompt_mismatches = sum(key not in resolved_prompts or resolved_prompts[key] != value
                                    for key, value in original_prompts.items())
        print(json.dumps({'history_diagnostic': history_delta, 'previous_exact_set_check': exact_match,
                          'resolved_system_prompts_changed_or_missing': prompt_mismatches}), flush=True)
        if not args.diagnose_history and not exact_match:
            raise RuntimeError('historical session/message sets differ; see count-only diagnostic')
        for name in ('state.db', 'kanban.db', 'verification_evidence.db', 'response_store.db'):
            with sqlite3.connect(home / name) as db:
                if db.execute('pragma integrity_check').fetchone()[0] != 'ok':
                    raise RuntimeError('database integrity failed after lifecycle')
        print(json.dumps({'fixture_gateway_lifecycle': 'ok', 'cycles': events,
                          'original_history_unchanged': exact_match, 'four_database_integrities': 'ok',
                          'diagnosis_only': args.diagnose_history,
                          'production_pid_unchanged': True, 'real_credentials_loaded': False}))
    finally:
        subprocess.run(['systemctl', 'stop', unit], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=20)
        subprocess.run(['systemctl', 'reset-failed', unit], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=10)
        if subprocess.check_output(['systemctl', 'show', 'hermes-gateway.service', '-p', 'MainPID']) != production_before:
            raise RuntimeError('production PID changed during fixture rehearsal')


if __name__ == '__main__':
    main()
