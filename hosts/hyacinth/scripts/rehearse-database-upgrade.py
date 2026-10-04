#!/usr/bin/env python3
"""Repeat only SessionDB migrations on private copies; no gateway or model runs.

Rollback here proves old-code readability of the original snapshot, NOT a Linux
service rollback or dependency compatibility. Those remain separate gates.
"""
from __future__ import annotations
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import sys
import tempfile

DATABASES = ('state.db', 'kanban.db', 'verification_evidence.db', 'response_store.db')


def file_sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(chunk)
    return digest.hexdigest()


def metrics(path: Path) -> dict:
    connection = sqlite3.connect(f'file:{path}?mode=ro', uri=True)
    try:
        assert connection.execute('PRAGMA integrity_check').fetchone()[0] == 'ok'
        counts = {table: connection.execute(f'SELECT count(*) FROM {table}').fetchone()[0]
                  for table in ('sessions', 'messages')}
        digest = hashlib.sha256()
        for row in connection.execute('SELECT id, session_id, role, content FROM messages ORDER BY id'):
            digest.update(json.dumps(row, ensure_ascii=False).encode())
            digest.update(b'\n')
        sessions = hashlib.sha256()
        for row in connection.execute('SELECT id FROM sessions ORDER BY id'):
            sessions.update(json.dumps(row).encode())
            sessions.update(b'\n')
        version = connection.execute('SELECT version FROM schema_version').fetchone()[0]
        return dict(counts, transcript_sha256=digest.hexdigest(),
                    session_ids_sha256=sessions.hexdigest(), schema_version=version)
    finally:
        connection.close()


CHILD = '''
import sys, socket
from pathlib import Path
sys.path.insert(0, sys.argv[1])
def deny_network(*args, **kwargs):
    raise RuntimeError("network disabled for database migration rehearsal")
socket.socket.connect = deny_network
socket.socket.connect_ex = deny_network
socket.create_connection = deny_network
import hermes_state
assert Path(hermes_state.__file__).resolve() == (Path(sys.argv[1]) / "hermes_state.py").resolve()
db = hermes_state.SessionDB(Path(sys.argv[2]) / "state.db")
db.close()
'''


def migrate(source: Path, home: Path, python: Path) -> None:
    user_home = home / 'isolated-user'
    user_home.mkdir(mode=0o700)
    environment = {
        'HOME': str(user_home), 'HERMES_HOME': str(home),
        'PATH': str(python.parent) + os.pathsep + '/usr/bin:/bin',
        'LANG': 'C.UTF-8', 'TZ': 'UTC', 'PYTHONHASHSEED': '0',
    }
    result = subprocess.run([str(python), '-c', CHILD, str(source), str(home)],
                            env=environment, cwd=home, capture_output=True, timeout=120)
    # Captured output stays private: exceptions may include transcript fragments.
    log = home / 'migration-output.log'
    log.write_bytes(result.stdout + result.stderr)
    log.chmod(0o600)
    if result.returncode:
        raise RuntimeError(f'migration process failed with exit {result.returncode}; inspect private log: {log}')


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--snapshot-dir', type=Path, required=True)
    parser.add_argument('--source', type=Path, required=True)
    parser.add_argument('--baseline-source', type=Path, required=True)
    parser.add_argument('--python', type=Path, required=True)
    parser.add_argument('--baseline-python', type=Path)
    args = parser.parse_args()
    snapshot = args.snapshot_dir.resolve()
    source = args.source.resolve()
    baseline = args.baseline_source.resolve()
    python = args.python.absolute()  # retain the venv entry point, not its base-interpreter symlink
    baseline_python = (args.baseline_python or args.python).absolute()
    for name in DATABASES:
        if not (snapshot / name).is_file():
            parser.error(f'missing {name}')
    for tree in (source, baseline):
        if not (tree / 'hermes_state.py').is_file():
            parser.error('source must contain hermes_state.py')
    if not python.is_file() or not baseline_python.is_file():
        parser.error('Python executable absent')
    before = metrics(snapshot / 'state.db')
    # All new writes stay in a sibling of the private snapshot, never in Git/live state.
    root = Path(tempfile.mkdtemp(prefix='rehearsal.', dir=snapshot.parent))
    root.chmod(0o700)
    original_hashes = {}
    for name in DATABASES:
        original_hashes[name] = file_sha256(snapshot / name)
    results = {}
    for label, tree in (('target', source), ('rollback_original_snapshot', baseline)):
        home = root / label
        home.mkdir(mode=0o700)
        for name in DATABASES:
            shutil.copyfile(snapshot / name, home / name)
            (home / name).chmod(0o600)
        (home / 'config.yaml').write_text('approvals:\n  mode: manual\n  cron_mode: deny\n  unattended_mode: deny\n')
        (home / 'config.yaml').chmod(0o600)
        migrate(tree, home, baseline_python if label == 'rollback_original_snapshot' else python)
        after = metrics(home / 'state.db')
        for key in ('sessions', 'messages', 'transcript_sha256', 'session_ids_sha256'):
            if after[key] != before[key]:
                raise RuntimeError(f'{label}: history preservation failed for {key}')
        results[label] = after
    for name in DATABASES:
        assert file_sha256(snapshot / name) == original_hashes[name]
    report = {'status': 'ok', 'before': before, 'results': results,
              'original_snapshot_unchanged': True, 'network_enabled': False,
              'gateway_started': False,
              'limitation': 'SessionDB only; gateway lifecycle and other store migrations not rehearsed',
              'platform': sys.platform,
              'rollback_original_dependencies': args.baseline_python is not None}
    report_path = root / 'report.json'
    report_path.write_text(json.dumps(report, indent=2) + '\n')
    report_path.chmod(0o600)
    print(json.dumps(dict(report, report_path=str(report_path)), indent=2))


if __name__ == '__main__':
    main()
