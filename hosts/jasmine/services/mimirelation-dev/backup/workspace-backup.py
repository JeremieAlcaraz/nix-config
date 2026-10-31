#!/usr/bin/env python3
"""Jasmine only: encrypted workspace backup, with optional isolated restore proof."""
import argparse
import fcntl
import fnmatch
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time

HERE = Path(__file__).resolve().parent
C = json.loads((HERE / 'config.json').read_text())
ROOTS = [Path(p) for p in C['sources']]
STATE = Path(C['state'])


def command(args, **kw):
    return subprocess.run(args, check=True, capture_output=True, text=True, **kw).stdout


def restic(*args):
    # Existing root-only credential references stay in their original files.
    script = 'set -eu; source "$1"; shift; export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG HOME XDG_CACHE_HOME; exec restic "$@"'
    return command(['/bin/bash', '-c', script, 'workspace-restic', C['restic_config'], *args])


def sha(path):
    digest = hashlib.sha256()
    with path.open('rb') as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(block)
    return digest.hexdigest()


def manifest(prefix=Path('/')):
    result = {}
    for original in ROOTS:
        root = prefix / str(original).lstrip('/')
        assert root.is_dir() and not root.is_symlink()
        for parent, dirs, files in os.walk(root, followlinks=False):
            dirs[:] = sorted(d for d in dirs if d not in C['exclude_directories']
                             and not any(fnmatch.fnmatch(d, p) for p in C['exclude_files']))
            for name in sorted(files + [d for d in dirs if (Path(parent) / d).is_symlink()]):
                if any(fnmatch.fnmatch(name, pattern) for pattern in C['exclude_files']):
                    continue
                path = Path(parent) / name
                key = str(original / path.relative_to(root))
                result[key] = 'link:' + os.readlink(path) if path.is_symlink() else sha(path)
    return result


def verify_restored_exclusions(prefix):
    for original in ROOTS:
        root = prefix / str(original).lstrip('/')
        for parent, dirs, files in os.walk(root, followlinks=False):
            for name in dirs + files:
                assert name not in C['exclude_directories'] and not any(
                    fnmatch.fnmatch(name, pattern) for pattern in C['exclude_files']
                ), 'Excluded path unexpectedly present in restored snapshot'


def write(name, data):
    dest = STATE / name
    temp = dest.with_suffix('.tmp')
    temp.write_text(json.dumps(data, indent=2) + '\n')
    temp.chmod(0o600)
    temp.replace(dest)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--verify-restore', action='store_true')
    options = parser.parse_args()
    assert os.geteuid() == 0 and command(['hostname']).strip() == C['host'] == 'jasmine'
    os.umask(0o077)
    STATE.mkdir(mode=0o700, parents=True, exist_ok=True)
    with open('/run/jasmine-workspace-backup.lock', 'w') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        before_service = command(['systemctl', 'show', 'mimirelation', '--property=ActiveState,MainPID'])
        fixture = ROOTS[0] / '.workspace-backup-proof-856.txt'
        proof = 'Jasmine uncommitted workspace restore proof ' + os.urandom(16).hex() + '\n'
        excluded_fixture = ROOTS[0] / '.env.workspace-backup-proof-856'
        created = False
        excluded_created = False
        try:
            if options.verify_restore:
                with fixture.open('x') as f:
                    f.write(proof)
                created = True
                with excluded_fixture.open('x') as f:
                    f.write('FICTIONAL_EXCLUSION_PROOF=' + proof)
                excluded_created = True
            before = manifest()
            args = ['backup', '--json', '--host', C['host'], '--tag', C['tag']]
            for pattern in C['exclude_directories'] + C['exclude_files']:
                args += ['--exclude', pattern]
            raw = restic(*args, *C['sources'])
            summary = [json.loads(line) for line in raw.splitlines() if line.startswith('{')]
            snapshots = [s['snapshot_id'] for s in summary if s.get('message_type') == 'summary' and s.get('snapshot_id')]
            assert len(snapshots) == 1
            snapshot = snapshots[0]
            assert before == manifest(), 'Workspace changed during backup; no verified success'
            result = {'snapshot': snapshot, 'time': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()),
                      'tag': C['tag'], 'files': len(before),
                      'manifestSha256': hashlib.sha256(json.dumps(before, sort_keys=True).encode()).hexdigest()}
            if options.verify_restore:
                with tempfile.TemporaryDirectory(prefix='jasmine-workspace-restore-', dir='/var/tmp') as temp:
                    restored = Path(temp)
                    restic('restore', snapshot, '--target', str(restored))
                    assert manifest(restored) == before, 'Restored file graph mismatch'
                    verify_restored_exclusions(restored)
                    assert not (restored / str(excluded_fixture).lstrip('/')).exists()
                    copy = restored / str(fixture).lstrip('/')
                    assert copy.read_text() == proof
                    git = restored / str(ROOTS[0]).lstrip('/')
                    head = command(['git', '-C', str(git), 'rev-parse', 'HEAD']).strip()
                    assert head == command(['git', '-C', str(ROOTS[0]), 'rev-parse', 'HEAD']).strip()
                    result.update(restoreVerified=True, uncommittedProofVerified=True, exclusionsVerified=True, gitHead=head)
                    write('restore-proof.json', result)
            restic('forget', '--host', C['host'], '--tag', C['tag'],
                   '--keep-daily', str(C['keep_daily']), '--keep-weekly', str(C['keep_weekly']))
            assert command(['systemctl', 'show', 'mimirelation', '--property=ActiveState,MainPID']) == before_service
            write('last-success.json', result)
            print(json.dumps(result))
        finally:
            if created and fixture.exists() and fixture.read_text() == proof:
                fixture.unlink()
            if excluded_created and excluded_fixture.exists() and excluded_fixture.read_text() == 'FICTIONAL_EXCLUSION_PROOF=' + proof:
                excluded_fixture.unlink()


if __name__ == '__main__':
    main()
