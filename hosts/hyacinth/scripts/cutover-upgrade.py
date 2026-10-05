#!/usr/bin/env python3
"""CT113 cutover with original-path source/runtime rollback. Explicit approval required."""
import argparse
from contextlib import closing
from datetime import datetime
import hashlib
import fcntl
import importlib.util
import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import time

SHA = '83eef741bd07d5d39d5d5ecb4b9bba022c9544fb'
SOURCE = Path('/root/c/hermes-agent')
RELEASE = Path('/root/c/hermes-agent.releases') / SHA
RUNTIME = Path('/root/.local/state/hermes-runtime')
OLD_SOURCE = SOURCE.with_name('hermes-agent.previous-842')
OLD_RUNTIME = RUNTIME.with_name('hermes-runtime.previous-842')
STATE = Path('/root/.local/state/hermes-upgrade-842/cutover.json')
SERVICE = 'hermes-gateway.service'


def run(args, timeout=30, **kwargs):
    return subprocess.run(args, check=True, capture_output=True, text=True, timeout=timeout, **kwargs).stdout


def properties(service=SERVICE):
    return dict(line.split('=', 1) for line in run([
        'systemctl', 'show', service, '-p', 'MainPID', '-p', 'ActiveState'
    ]).splitlines() if '=' in line)


def package(path):
    return run([str(path / 'venv/bin/python'), '-I', '-c',
                'import importlib.metadata; print(importlib.metadata.version("hermes-agent"))']).strip()


def policy():
    # Parse in the deployed environment; only non-secret fields leave that process.
    return json.loads(run([str(SOURCE / 'venv/bin/python'), '-c',
        'import json,yaml; from pathlib import Path; '
        'c=yaml.safe_load(Path("/root/.local/state/hermes-runtime/config.yaml").read_text()) or {}; '
        'print(json.dumps({"auto_prune":(c.get("sessions") or {}).get("auto_prune")}))']))


def runtime_status():
    return json.loads((RUNTIME / 'gateway_state.json').read_text())


def metrics(home):
    result = {}
    with closing(sqlite3.connect(f'file:{home}/state.db?mode=ro', uri=True)) as db:
        for table, columns in (('sessions', 'id'), ('messages', 'id,session_id,role,content')):
            rows = db.execute(f'SELECT {columns} FROM {table} ORDER BY id')
            digest, count = hashlib.sha256(), 0
            for row in rows:
                digest.update(json.dumps(row, ensure_ascii=False).encode())
                digest.update(b'\n')
                count += 1
            result[table] = {'count': count, 'sha256': digest.hexdigest()}
    return result


def preserved_history(original, current):
    # New Telegram traffic may append rows after startup; original rows must survive unchanged.
    with closing(sqlite3.connect(f'file:{original}/state.db?mode=ro', uri=True)) as before, \
            closing(sqlite3.connect(f'file:{current}/state.db?mode=ro', uri=True)) as after:
        for table, columns in (('sessions', 'id'), ('messages', 'id,session_id,role,content')):
            old = {row[0]: row for row in before.execute(f'SELECT {columns} FROM {table}')}
            new = {row[0]: row for row in after.execute(f'SELECT {columns} FROM {table}')}
            if any(key not in new or new[key] != row for key, row in old.items()):
                return False
    return True


def save(state):
    STATE.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    temp = STATE.with_suffix('.tmp')
    with temp.open('w') as stream:
        os.chmod(temp, 0o600)
        json.dump(state, stream)
        stream.flush()
        os.fsync(stream.fileno())
    os.replace(temp, STATE)


def exchange(left, right):
    spec = importlib.util.spec_from_file_location('exchange_paths', Path(__file__).with_name('exchange-upgrade-paths.py'))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    module.exchange(left, right)


def planned_stop():
    pid = int(properties()['MainPID'])
    if pid <= 1:
        return
    if SERVICE not in Path(f'/proc/{pid}/cgroup').read_text():
        raise RuntimeError('refuse stop: PID is not owned by production unit')
    env = {'HOME': '/root', 'HERMES_HOME': str(RUNTIME), 'PATH': '/usr/bin:/bin'}
    run([str(SOURCE / 'venv/bin/python'), '-c',
         'import sys; from gateway.status import write_planned_stop_marker; '
         'assert write_planned_stop_marker(int(sys.argv[1]))', str(pid)], cwd=SOURCE, env=env)
    run(['systemctl', 'stop', SERVICE], timeout=100)
    if int(properties()['MainPID']) != 0:
        raise RuntimeError('gateway did not stop')


def start_and_wait(version):
    run(['systemctl', 'start', SERVICE])
    deadline = time.monotonic() + 90
    while time.monotonic() < deadline:
        status = runtime_status()
        service = properties()
        if (service['ActiveState'] == 'active' and int(service['MainPID']) > 1
                and status.get('pid') == int(service['MainPID'])
                and status.get('gateway_state') == 'running'):
            if version == '0.21.5':
                telegram_ready = any(
                    (name == 'telegram' or name.endswith(':telegram'))
                    and entry.get('state') == 'connected'
                    and entry.get('writer_pid') == int(service['MainPID'])
                    for name, entry in (status.get('platforms') or {}).items())
                if not telegram_ready:
                    time.sleep(2)
                    continue
            if package(SOURCE) != version:
                raise RuntimeError('active package identity mismatch')
            return service
        time.sleep(2)
    raise RuntimeError('gateway readiness timeout')


def rollback(state):
    planned_stop()
    # Inodes make compensation idempotent even if power failed between exchange and journal update.
    if SOURCE.is_symlink() and SOURCE.resolve() == RELEASE.resolve():
        exchange(SOURCE, OLD_SOURCE)
    if RUNTIME.stat().st_ino != state['original_runtime_inode']:
        exchange(RUNTIME, OLD_RUNTIME)
    if SOURCE.stat().st_ino != state['original_source_inode']:
        raise RuntimeError('original source not restored')
    if metrics(RUNTIME) != state['original_history']:
        raise RuntimeError('original historical data not restored')
    state['phase'] = 'rolled_back'
    state['service'] = start_and_wait('0.17.0')
    save(state)
    # Failed candidate runtime/source reference remains parked, never deleted.


def activate(expected_pid):
    if STATE.exists() or OLD_SOURCE.exists() or OLD_SOURCE.is_symlink() or OLD_RUNTIME.exists():
        raise RuntimeError('previous cutover artifacts exist; inspect, never overwrite')
    if SOURCE.is_symlink() or package(SOURCE) != '0.17.0' or package(RELEASE) != '0.21.5':
        raise RuntimeError('unexpected baseline or candidate identity')
    prepared = json.loads((RELEASE / '.infra-prepared.json').read_text())
    if prepared['candidate_sha'] != SHA or prepared['activated'] is not False:
        raise RuntimeError('candidate preparation marker mismatch')
    if policy()['auto_prune'] is not False:
        raise RuntimeError('history-preserving session policy must be explicit')
    service = properties()
    if service['ActiveState'] != 'active' or int(service['MainPID']) != expected_pid:
        raise RuntimeError('production PID changed since approval')
    busy = runtime_status().get('active_agents')
    if not isinstance(busy, int) or busy != 0:
        raise RuntimeError('gateway is busy or idle state is unknown; drain first')
    if properties('hermes-runtime-restic-backup.service')['ActiveState'] in ('active', 'activating'):
        raise RuntimeError('backup already running; wait before cutover')
    if Path('/root/.config/systemd/user/hermes-gateway.service').exists():
        raise RuntimeError('user unit file exists; prevent SDK auto-refresh from altering its ownership')
    user = subprocess.run(['systemctl', '--user', 'is-active', SERVICE], capture_output=True, text=True)
    if user.stdout.strip() == 'active':
        raise RuntimeError('duplicate user gateway exists')
    state = {'candidate_sha': SHA, 'phase': 'approved',
             'original_source_inode': SOURCE.stat().st_ino,
             'original_runtime_inode': RUNTIME.stat().st_ino}
    save(state)
    try:
        planned_stop()
        state['phase'] = 'stopped'
        state['snapshot_not_before'] = time.time()
        state['original_history'] = metrics(RUNTIME)
        save(state)
        # Final consistent cloud backup after drain; cold full-tree copy covers all runtime files.
        run(['systemctl', 'start', 'hermes-runtime-restic-backup.service'], timeout=120)
        state['backup_result'] = run(['systemctl', 'show', 'hermes-runtime-restic-backup.service', '-p', 'Result', '--value']).strip()
        if state['backup_result'] != 'success':
            raise RuntimeError('final native backup failed')
        snapshots = json.loads(run(['bash', '-c',
            'set +x; source /etc/hyacinth/hermes-runtime-restic-backup.env; '
            'test "$RESTIC_REPOSITORY" = rclone:gdrive_crocus:hyacinth-hermes-runtime || exit 2; '
            'export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG XDG_CACHE_HOME; '
            'restic snapshots --host hyacinth --tag hyacinth --tag hermes-gateway --json'], timeout=60))
        newest = max(snapshots, key=lambda item: item['time'])
        if datetime.fromisoformat(newest['time'].replace('Z', '+00:00')).timestamp() < state['snapshot_not_before']:
            raise RuntimeError('final snapshot predates gateway drain')
        state['snapshot_id'] = newest['id']
        save(state)
        shutil.copytree(RUNTIME, OLD_RUNTIME, symlinks=True, copy_function=shutil.copy2)
        if metrics(OLD_RUNTIME) != state['original_history']:
            raise RuntimeError('cold runtime copy mismatch')
        OLD_SOURCE.symlink_to(RELEASE, target_is_directory=True)
        state['phase'] = 'ready_to_exchange'
        save(state)
        exchange(RUNTIME, OLD_RUNTIME)
        exchange(SOURCE, OLD_SOURCE)
        state['phase'] = 'exchanged'
        save(state)
        state['service'] = start_and_wait('0.21.5')
        if policy()['auto_prune'] is not False:
            raise RuntimeError('candidate lost the no-prune policy')
        if not preserved_history(OLD_RUNTIME, RUNTIME):
            raise RuntimeError('original history differs; preserve candidate runtime and roll back')
        for name in ('state.db', 'kanban.db', 'verification_evidence.db', 'response_store.db'):
            with closing(sqlite3.connect(f'file:{RUNTIME}/{name}?mode=ro', uri=True)) as db:
                if db.execute('pragma integrity_check').fetchone()[0] != 'ok':
                    raise RuntimeError('database integrity failed')
        state['phase'] = 'activated_pending_e2e'
        save(state)
    except BaseException:
        if 'original_history' in state:
            rollback(state)
        else:
            run(['systemctl', 'start', SERVICE])
        raise
    print(json.dumps({'phase': state['phase'], 'candidate_sha': SHA, 'service': state['service']}))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--inspect', action='store_true')
    parser.add_argument('--activate', metavar='APPROVED_SHA')
    parser.add_argument('--expect-pid', type=int)
    parser.add_argument('--rollback', metavar='APPROVED_SHA')
    args = parser.parse_args()
    if os.geteuid() != 0 or os.uname().nodename not in ('hyacinth', 'hermes-runner'):
        parser.error('Hyacinth/CT113 root operator only')
    if args.inspect and not args.activate and not args.rollback:
        status = runtime_status()
        print(json.dumps({'service': properties(), 'active_agents': status.get('active_agents'),
                          'active_package': package(SOURCE), 'candidate_package': package(RELEASE),
                          'auto_prune': policy()['auto_prune'], 'runtime_pid': status.get('pid'),
                          'user_unit_file_exists': Path('/root/.config/systemd/user/hermes-gateway.service').exists(),
                          'cutover_journal_exists': STATE.exists()}))
    elif args.activate == SHA and args.expect_pid and not args.rollback:
        STATE.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        with (STATE.parent / 'cutover.lock').open('a') as operation_lock:
            os.chmod(operation_lock.name, 0o600)
            fcntl.flock(operation_lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            activate(args.expect_pid)
    elif args.rollback == SHA and args.expect_pid and not args.activate:
        with (STATE.parent / 'cutover.lock').open('a') as operation_lock:
            fcntl.flock(operation_lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            state = json.loads(STATE.read_text())
            if state['candidate_sha'] != SHA or int(properties()['MainPID']) != args.expect_pid:
                parser.error('rollback approval context changed')
            rollback(state)
            print(json.dumps({'phase': state['phase'], 'service': state['service']}))
    else:
        parser.error('explicit approved SHA and expected production PID required; no default activation')
