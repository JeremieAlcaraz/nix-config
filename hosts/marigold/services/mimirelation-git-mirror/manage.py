#!/usr/bin/env python3
"""MimiRelation-only complete Git mirror, historical Restic snapshots and restore proof.
No push, checkout modification, credential export or deletion of existing copies.
"""
import argparse
import fcntl
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import time

HERE = Path(__file__).resolve().parent
INFRA = HERE.parents[3]
REMOTE = 'gitea@host.tailnet.example:jeremiealcaraz/mimirelation.git'
DEST = Path.home() / 'mirrors/jeremiealcaraz/mimirelation.git'
LEGACY_DEST = Path.home() / 'c-mirrors/jeremiealcaraz/mimirelation.git'
STATE = Path.home() / '.local/state/infra/mimirelation-git-mirror'
PASSWORD = INFRA / 'hosts/marigold/backups/marigold-essentials/.env.password'
RESTIC = 'rclone:gdrive_backup:marigold-essentials'
TAG = 'mimirelation-git-mirror'
LABEL = 'com.jeremiealcaraz.mimirelation-git-mirror'


def run(args, **kwargs):
    return subprocess.run([str(x) for x in args], check=True, capture_output=True,
                          text=True, env=environment(), **kwargs).stdout.strip()


def environment():
    env = dict(os.environ)
    env['PATH'] = '/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin'
    env['GIT_TERMINAL_PROMPT'] = '0'
    env['GIT_SSH_COMMAND'] = 'ssh -o BatchMode=yes -o ConnectTimeout=15'
    env['RESTIC_PASSWORD_FILE'] = str(PASSWORD)
    # launchd owns the current login's socket; don't persist a session socket in a plist.
    if not env.get('SSH_AUTH_SOCK'):
        found = subprocess.run(['/bin/launchctl', 'getenv', 'SSH_AUTH_SOCK'],
                               capture_output=True, text=True)
        if found.returncode == 0 and found.stdout.strip():
            env['SSH_AUTH_SOCK'] = found.stdout.strip()
    return env


def git(*args):
    return run(['git', '--git-dir=' + str(DEST), *args])


def refs(path=None):
    path = DEST if path is None else path
    return run(['git', '--git-dir=' + str(path), 'for-each-ref',
                '--format=%(objectname) %(refname)'])


def verify(path=None):
    path = DEST if path is None else path
    assert run(['git', '--git-dir=' + str(path), 'rev-parse', '--is-bare-repository']) == 'true'
    assert not (path / 'shallow').exists()
    assert not (path / 'objects/info/alternates').exists()
    config = run(['git', '--git-dir=' + str(path), 'config', '--list'])
    assert 'promisor=true' not in config and 'partialclonefilter=' not in config
    run(['git', '--git-dir=' + str(path), 'fsck', '--full', '--strict'])
    objects = run(['git', '--git-dir=' + str(path), 'rev-list', '--objects', '--all', '--missing=print'])
    assert not any(line.startswith('?') for line in objects.splitlines()), 'Missing Git objects'
    # LFS payloads and submodule repositories require independent handling.
    # Refuse a completeness receipt until those are explicitly supported.
    commits = run(['git', '--git-dir=' + str(path), 'rev-list', '--all']).splitlines()
    for commit in commits:
        tree = run(['git', '--git-dir=' + str(path), 'ls-tree', '-r', commit])
        assert not any(line.startswith('160000 ') for line in tree.splitlines()), 'Submodules require separate mirrors'
    for line in objects.splitlines():
        oid, _, name = line.partition(' ')
        if name.endswith('.gitattributes') or name == '.gitattributes':
            assert 'filter=lfs' not in run(['git', '--git-dir=' + str(path), 'cat-file', '-p', oid]), 'LFS requires separate object backup'
    object_info = run(['git', '--git-dir=' + str(path), 'cat-file', '--batch-check=%(objectname) %(objecttype) %(objectsize)'],
                      input='\n'.join(line.split(' ', 1)[0] for line in objects.splitlines()) + '\n')
    for info in object_info.splitlines():
        oid, kind, size = info.split()
        if kind == 'blob' and int(size) <= 1024:
            content = subprocess.run(['git', '--git-dir=' + str(path), 'cat-file', '-p', oid],
                                     check=True, capture_output=True, env=environment()).stdout
            assert not content.startswith(b'version https://git-lfs.github.com/spec/v1'), 'LFS pointers require separate payload backup'
    return {'refs': len(refs(path).splitlines()), 'objects': len(objects.splitlines())}


def snapshot():
    raw = run(['restic', '-r', RESTIC, 'backup', '--json', '--tag', TAG, str(DEST)])
    summaries = [json.loads(s) for s in raw.splitlines() if s.startswith('{')]
    ids = [s['snapshot_id'] for s in summaries if s.get('message_type') == 'summary' and s.get('snapshot_id')]
    assert len(ids) == 1
    return ids[0]


def sync():
    assert PASSWORD.is_file(), 'Existing backup password reference unavailable'
    DEST.parent.mkdir(parents=True, mode=0o700, exist_ok=True)
    previous = None
    if DEST.exists():
        assert not DEST.is_symlink() and git('remote', 'get-url', 'origin') == REMOTE
        assert git('config', '--get', 'remote.origin.pushurl') == 'disabled://read-only-mirror'
        verify()
        previous = snapshot()  # Preserve the old ref graph before any fetch rewrite/prune.
        git('-c', 'gc.auto=0', 'fetch', '--prune', 'origin')
    else:
        assert not LEGACY_DEST.exists(), 'Legacy mirror exists: relocate it explicitly before sync'
        # A failed clone stays visible for explicit inspection; no implicit cleanup/retry.
        run(['git', 'clone', '--mirror', REMOTE, DEST])
        git('config', 'remote.origin.pushurl', 'disabled://read-only-mirror')
        git('config', 'gc.auto', '0')
    actual = refs()
    advertised = run(['git', 'ls-remote', '--refs', REMOTE])
    assert sorted(actual.splitlines()) == sorted(s.replace('\t', ' ', 1) for s in advertised.splitlines()), 'Remote refs changed or differ'
    proof = verify()
    snap = snapshot()
    result = dict(proof, time=time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()),
                  destination=str(DEST), snapshot=snap, previousSnapshot=previous,
                  sizeBytes=sum(p.stat().st_size for p in DEST.rglob('*') if p.is_file()))
    save('last-sync.json', result)
    return result


def restore(snapshot_id):
    assert len(snapshot_id) in (8, 64) and all(c in '0123456789abcdef' for c in snapshot_id)
    with tempfile.TemporaryDirectory(prefix='mimirelation-mirror-restore-') as directory:
        root = Path(directory)
        run(['restic', '-r', RESTIC, 'restore', snapshot_id, '--target', root])
        candidates = [(path, root / str(path).lstrip('/')) for path in (DEST, LEGACY_DEST)]
        found = [(path, restored) for path, restored in candidates if restored.is_dir()]
        assert len(found) == 1, 'Snapshot mirror location absent or ambiguous'
        source_path, restored = found[0]
        proof = verify(restored)
        assert refs(restored) == refs(), 'Snapshot refs differ from current mirror'
        copy = root / 'independent.git'
        run(['git', 'clone', '--mirror', '--no-hardlinks', restored, copy])
        verify(copy)
        assert refs(copy) == refs(restored)
        checkout = root / 'checkout'
        run(['git', 'clone', '--no-hardlinks', copy, checkout])
        assert (checkout / 'package.json').is_file()
        assert not run(['git', '-C', checkout, 'status', '--porcelain'])
        assert run(['git', '-C', checkout, 'rev-parse', 'HEAD']) == git('rev-parse', 'HEAD')
        assert not (checkout / 'node_modules').exists()
        result = dict(proof, snapshot=snapshot_id, snapshotSourcePath=str(source_path),
                      restored=True, independentCheckout=True,
                      time=time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()))
        save('restore-proof.json', result)
        return result


def save(name, value):
    temporary = STATE / (name + '.tmp')
    temporary.write_text(json.dumps(value, indent=2) + '\n')
    temporary.chmod(0o600)
    temporary.replace(STATE / name)


def install():
    assert (STATE / 'restore-proof.json').is_file(), 'Test restoration before enabling automation'
    python = shutil.which('python3')
    assert python
    logs = Path.home() / '.local/log/mimirelation-git-mirror'
    logs.mkdir(parents=True, exist_ok=True)
    target = Path.home() / 'Library/LaunchAgents' / (LABEL + '.plist')
    target.parent.mkdir(parents=True, exist_ok=True)
    data = {'Label': LABEL, 'ProgramArguments': [python, str(HERE / 'manage.py'), 'sync'],
            'StartInterval': 3600, 'RunAtLoad': False,
            'EnvironmentVariables': {'PATH': '/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin'},
            'StandardOutPath': str(logs / 'sync.log'), 'StandardErrorPath': str(logs / 'error.log')}
    with target.open('wb') as stream:
        plistlib.dump(data, stream)
    target.chmod(0o600)
    domain = 'gui/' + str(os.getuid())
    probe = subprocess.run(['launchctl', 'print', domain + '/' + LABEL], capture_output=True)
    if probe.returncode == 0:
        run(['launchctl', 'bootout', domain + '/' + LABEL])
    run(['launchctl', 'bootstrap', domain, target])
    run(['launchctl', 'print', domain + '/' + LABEL])
    return {'installed': str(target), 'intervalSeconds': 3600}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('phase', choices=['dry-run', 'sync', 'verify', 'restore', 'install'])
    parser.add_argument('--snapshot')
    args = parser.parse_args()
    if args.phase in ('dry-run', 'sync', 'install'):
        # Compatibility entrypoints use the generic lightweight job; historical
        # Restic snapshots remain available only through explicit restore tooling.
        subprocess.run([sys.executable, str(HERE.parent / 'git-mirrors/sync.py'), 'plan' if args.phase == 'dry-run' else args.phase], check=True)
        return
    if args.phase == 'dry-run':
        print(json.dumps({'remote': REMOTE, 'destination': str(DEST), 'backup': RESTIC,
                          'tag': TAG, 'push': False, 'historicalBackupBeforeFetch': True}, indent=2))
        return
    os.umask(0o077)
    STATE.mkdir(parents=True, mode=0o700, exist_ok=True)
    with (STATE / 'operation.lock').open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if args.phase == 'sync':
            result = sync()
        elif args.phase == 'verify':
            result = verify()
        elif args.phase == 'restore':
            result = restore(args.snapshot or json.loads((STATE / 'last-sync.json').read_text())['snapshot'])
        else:
            result = install()
        print(json.dumps(result, indent=2))


if __name__ == '__main__':
    main()
