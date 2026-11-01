#!/usr/bin/env python3
"""Preserve legacy MimiRelation data; explicitly retire only an unchanged, protected checkout.
Fixed source, verified restore required, independent engine preserved, no automatic replay.
"""
import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import tempfile
import time

import manage

SOURCE = Path.home() / 'c/mimirelation'
ENGINE = Path.home() / 'c/mimirelation-pi-engine'
STATE = manage.STATE / 'retirement'
TAG = 'mimirelation-retirement'
EXCLUDE = {'node_modules', 'dist', '.output', '.wxt', '.DS_Store', '__pycache__'}


def git(path, *args):
    return manage.run(['git', '--git-dir=' + str(path), *args])


def digest(path):
    h = hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            h.update(chunk)
    return h.hexdigest()


def manifest(root):
    result = {}
    for path in sorted(root.rglob('*')):
        if path == root / 'manifest.json':
            continue
        rel = str(path.relative_to(root))
        if path.is_symlink():
            result[rel] = {'symlink': str(path.readlink())}
        elif path.is_file():
            result[rel] = {'sha256': digest(path), 'bytes': path.stat().st_size}
    return result


def source_state():
    return {
        'refs': manage.refs(SOURCE / '.git'),
        'objects': git(SOURCE / '.git', 'cat-file', '--batch-all-objects', '--batch-check=%(objectname) %(objecttype) %(objectsize)'),
        'mainStatus': manage.run(['git', '-C', SOURCE, 'status', '--porcelain']),
        'engineHead': manage.run(['git', '-C', ENGINE, 'rev-parse', 'HEAD']),
        'engineStatus': manage.run(['git', '-C', ENGINE, 'status', '--porcelain']),
    }


def check_copy(root, expected):
    assert manifest(root) == expected, 'Preservation file hashes differ'
    git(root / 'git', 'fsck', '--full', '--strict')
    dbs = sorted((root / 'local/var/pocketbase').rglob('*.db'))
    for path in dbs:
        with sqlite3.connect(path.as_uri() + '?mode=ro&immutable=1', uri=True) as database:
            assert database.execute('PRAGMA quick_check').fetchall() == [('ok',)], 'SQLite integrity refused'
    return len(dbs)


def preserve():
    assert SOURCE.is_dir() and (SOURCE / '.git').is_dir() and not (SOURCE / '.git').is_symlink()
    assert not (SOURCE / '.git/index.lock').exists(), 'Active/stale source lock needs inspection'
    assert not (SOURCE / '.git/shallow').exists(), 'Shallow source requires separate handling'
    assert not (SOURCE / '.git/objects/info/alternates').exists(), 'External object stores require separate handling'
    assert manage.run(['git', '-C', SOURCE, 'remote', 'get-url', 'origin']) == manage.REMOTE
    before = source_state()
    assert not before['mainStatus'], 'Uncommitted tracked work requires separate review'
    # Refuse copying a live PocketBase directory. Do not print its file names/data.
    probe = subprocess.run(['lsof', '-nP', '+D', str(SOURCE / 'var/pocketbase')], capture_output=True)
    assert probe.returncode == 1, 'PocketBase files may be open; inspect before preserving'
    name = time.strftime('%Y%m%dT%H%M%SZ', time.gmtime())
    target = STATE / name
    assert not target.exists(), 'Existing attempt: inspect receipt, never overwrite'
    target.mkdir(mode=0o700)
    git_before = manifest(SOURCE / '.git')
    shutil.copytree(SOURCE / '.git', target / 'git', symlinks=True)
    assert git_before == manifest(SOURCE / '.git') == manifest(target / 'git'), 'Git changed while copying'
    # This is a static recovery copy, separate from the Gitea mirror and live common dir.
    git(target / 'git', 'config', 'core.bare', 'true')
    listing = subprocess.run(['git', '-C', str(SOURCE), 'ls-files', '-z', '--others', '--ignored', '--exclude-standard'],
                             check=True, capture_output=True, env=manage.environment()).stdout
    files = [os.fsdecode(name) for name in listing.split(b'\0') if name]
    local_before = {}
    for name in files:
        relative = Path(name)
        assert not relative.is_absolute() and '..' not in relative.parts
        if any(part in EXCLUDE for part in relative.parts):
            continue
        path = SOURCE / relative
        output = target / 'local' / relative
        output.parent.mkdir(parents=True, exist_ok=True)
        if path.is_symlink():
            output.symlink_to(path.readlink())
        else:
            local_before[name] = digest(path)
            shutil.copy2(path, output)
            assert digest(output) == local_before[name]
    assert all(digest(SOURCE / name) == want for name, want in local_before.items()), 'Local files changed while copying'
    assert source_state() == before, 'Source Git or linked worktree changed during preservation'
    assert manage.refs(target / 'git') == before['refs']
    assert git(target / 'git', 'cat-file', '--batch-all-objects', '--batch-check=%(objectname) %(objecttype) %(objectsize)') == before['objects']
    expected = manifest(target)
    (target / 'manifest.json').write_text(json.dumps(expected, sort_keys=True, indent=2) + '\n')
    db_count = check_copy(target, expected)
    raw = manage.run(['restic', '-r', manage.RESTIC, 'backup', '--json', '--tag', TAG, str(target)])
    snapshots = [json.loads(line)['snapshot_id'] for line in raw.splitlines()
                 if line.startswith('{') and json.loads(line).get('message_type') == 'summary']
    assert len(snapshots) == 1
    snapshot = snapshots[0]
    # Persist acknowledgement before restore: transport failure must not trigger a replay.
    receipt = {'phase': 'snapshot-created', 'snapshot': snapshot, 'source': str(SOURCE),
               'preservation': str(target), 'tag': TAG, 'time': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())}
    receipt_path = STATE / 'receipt.json'
    receipt_path.write_text(json.dumps(receipt, indent=2) + '\n')
    with tempfile.TemporaryDirectory(prefix='mimirelation-retirement-restore-') as directory:
        root = Path(directory)
        manage.run(['restic', '-r', manage.RESTIC, 'restore', snapshot, '--target', root])
        restored = root / str(target).lstrip('/')
        assert json.loads((restored / 'manifest.json').read_text()) == expected
        assert check_copy(restored, expected) == db_count
        assert manage.refs(restored / 'git') == before['refs']
        assert git(restored / 'git', 'cat-file', '--batch-all-objects', '--batch-check=%(objectname) %(objecttype) %(objectsize)') == before['objects']
    assert source_state() == before, 'Live Git or linked worktree changed during backup'
    receipt.update(phase='restore-verified', refs=len(before['refs'].splitlines()),
                   objects=len(before['objects'].splitlines()), sqliteDatabases=db_count,
                   files=len(expected), bytes=sum(v.get('bytes', 0) for v in expected.values()),
                   linkedWorktreePreserved=True, deletionPerformed=False)
    receipt_path.write_text(json.dumps(receipt, indent=2) + '\n')
    return receipt


def retire():
    deletion = STATE / 'deletion.json'
    assert not deletion.exists(), 'Existing deletion receipt: inspect, never replay'
    receipt = json.loads((STATE / 'receipt.json').read_text())
    assert receipt['phase'] == 'restore-verified'
    saved = Path(receipt['preservation'])
    assert saved.resolve().is_relative_to(STATE.resolve())
    expected = json.loads((saved / 'manifest.json').read_text())
    check_copy(saved, expected)
    assert SOURCE.is_dir() and not SOURCE.is_symlink() and (SOURCE / '.git').is_dir()
    assert not (SOURCE / '.git/index.lock').exists()
    assert (ENGINE / '.git').is_dir() and not (ENGINE / '.git/objects/info/alternates').exists()
    common = Path(manage.run(['git', '-C', ENGINE, 'rev-parse', '--git-common-dir']))
    common = common if common.is_absolute() else ENGINE / common
    assert common.resolve() == (ENGINE / '.git').resolve(), 'Engine still shares Git metadata'
    assert manage.run(['git', '-C', SOURCE, 'worktree', 'list', '--porcelain']).count('worktree ') == 1
    before = source_state()
    assert not manage.run(['git', '-C', SOURCE, 'status', '--porcelain', '--untracked-files=all'])
    assert before['refs'] == manage.refs(saved / 'git')
    assert before['objects'] == git(saved / 'git', 'cat-file', '--batch-all-objects', '--batch-check=%(objectname) %(objecttype) %(objectsize)')
    assert git(SOURCE / '.git', 'rev-parse', 'HEAD') == git(saved / 'git', 'rev-parse', 'HEAD')
    config = lambda p: sorted(line for line in git(p, 'config', '--local', '--list').splitlines() if not line.startswith('core.bare='))
    assert config(SOURCE / '.git') == config(saved / 'git'), 'Local Git configuration changed since preservation'
    listing = subprocess.run(['git', '-C', str(SOURCE), 'ls-files', '-z', '--others', '--ignored', '--exclude-standard'],
                             check=True, capture_output=True, env=manage.environment()).stdout
    for name in listing.split(b'\0'):
        if not name:
            continue
        rel = Path(os.fsdecode(name))
        if any(part in EXCLUDE for part in rel.parts):
            continue
        live, preserved = SOURCE / rel, saved / 'local' / rel
        if live.is_symlink():
            assert preserved.is_symlink() and live.readlink() == preserved.readlink(), 'Ignored symlink changed'
        else:
            assert preserved.is_file() and digest(live) == digest(preserved), 'Ignored local file changed or unprotected'
    opened = subprocess.run(['lsof', '-nP', '+D', str(SOURCE)], capture_output=True)
    assert opened.returncode in (0, 1) and not opened.stderr.strip(), 'Checkout cannot be fully inspected'
    rows = [line.split() for line in opened.stdout.decode().splitlines()[1:]]
    # Idle shells may retain only the directory as cwd. Preserve those processes;
    # refuse any open file, subdirectory or active command before deleting data.
    idle_shells = []
    for row in rows:
        assert len(row) >= 9 and row[0] in ('zsh', 'bash', 'fish') and row[3] == 'cwd' and row[-1] == str(SOURCE), 'Checkout has open files'
        idle_shells.append(int(row[1]))
    processes = subprocess.run(['ps', '-axo', 'pid=,ppid=,comm='], check=True, capture_output=True, text=True)
    assert not any(int(line.split()[1]) in idle_shells for line in processes.stdout.splitlines()), 'Shell in checkout has an active child'
    files = manifest(SOURCE)
    assert source_state() == before
    quarantine = STATE / ('checkout-to-delete-' + str(time.time_ns()))
    assert SOURCE.stat().st_dev == STATE.stat().st_dev
    record = {'phase': 'verified', 'source': str(SOURCE), 'preservation': str(saved),
              'snapshot': receipt['snapshot'], 'quarantine': str(quarantine),
              'bytes': sum(item.get('bytes', 0) for item in files.values()),
              'idleShellCwds': idle_shells}
    deletion.write_text(json.dumps(record, indent=2) + '\n')
    SOURCE.rename(quarantine)
    record['phase'] = 'quarantined'
    deletion.write_text(json.dumps(record, indent=2) + '\n')
    assert manifest(quarantine) == files, 'Checkout changed during retirement: quarantine retained'
    shutil.rmtree(quarantine)
    assert not SOURCE.exists()
    assert manage.run(['git', '-C', ENGINE, 'rev-parse', 'HEAD']) == before['engineHead']
    assert manage.run(['git', '-C', ENGINE, 'status', '--porcelain']) == before['engineStatus']
    record.update(phase='complete', sourceAbsent=True, enginePreserved=True,
                  time=time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()))
    deletion.write_text(json.dumps(record, indent=2) + '\n')
    return record


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('phase', choices=['plan', 'preserve', 'retire', 'status'], nargs='?', default='plan')
    args = parser.parse_args()
    if args.phase == 'plan':
        print(json.dumps({'source': str(SOURCE), 'linkedWorktree': str(ENGINE),
                          'preserve': ['all Git refs and objects', 'non-build ignored local files', 'PocketBase'],
                          'backup': manage.RESTIC, 'tag': TAG, 'delete': False}, indent=2))
        return
    os.umask(0o077)
    STATE.mkdir(parents=True, exist_ok=True, mode=0o700)
    with (STATE / 'operation.lock').open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if args.phase == 'retire':
            result = retire()
        elif args.phase == 'status':
            result = json.loads((STATE / 'receipt.json').read_text())
        else:
            assert not (STATE / 'receipt.json').exists(), 'Existing receipt: inspect status, never replay'
            assert not any(p.is_dir() for p in STATE.iterdir()), 'Existing attempt: inspect preservation state, never replay'
            result = preserve()
        print(json.dumps(result, indent=2))


if __name__ == '__main__':
    main()
