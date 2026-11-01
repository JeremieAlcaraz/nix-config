#!/usr/bin/env python3
"""Make the existing MimiRelation Pi experiment a standalone Git checkout in place.
Preserve live working files, branch/index/config/refs/objects and verify an encrypted restore
before replacing the shared gitfile. No clone checkout, reset, clean, branch creation or push.
"""
import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time

import manage

ENGINE = Path.home() / 'c/mimirelation-pi-engine'
PARENT = Path.home() / 'c/mimirelation'
STATE = manage.STATE / 'engine-detach'
EXCLUDED = {'node_modules', 'dist', '.output', '.wxt', '.cache', '__pycache__'}


def run(args):
    env = manage.environment()
    env['GIT_OPTIONAL_LOCKS'] = '0'
    return subprocess.run([str(x) for x in args], check=True, capture_output=True, env=env).stdout


def command(gitdir, worktree, *args):
    return run(['git', '--git-dir=' + str(gitdir), '--work-tree=' + str(worktree), *args])


def sha(data):
    return hashlib.sha256(data).hexdigest()


def manifest(root):
    out = {}
    for base, dirs, files in os.walk(root):
        dirs[:] = [n for n in dirs if n not in EXCLUDED and n != '.git']
        for name in list(dirs):
            p = Path(base) / name
            if p.is_symlink():
                out[str(p.relative_to(root))] = {'symlink': str(p.readlink())}
                dirs.remove(name)
        for name in files:
            if name == '.git':
                continue
            p = Path(base) / name
            out[str(p.relative_to(root))] = ({'symlink': str(p.readlink())} if p.is_symlink()
                else {'sha256': sha(p.read_bytes()), 'bytes': p.stat().st_size,
                      'executable': bool(p.stat().st_mode & 0o111)})
    return out


def state(gitdir, worktree):
    return {name: sha(command(gitdir, worktree, *args)) for name, args in {
        'head': ['rev-parse', 'HEAD'], 'branch': ['symbolic-ref', 'HEAD'],
        'status': ['status', '--porcelain=v1', '-z', '--untracked-files=all'],
        'stagedDiff': ['diff', '--cached', '--binary'], 'workingDiff': ['diff', '--binary'],
        'refs': ['for-each-ref', '--format=%(objectname) %(refname)'],
        'objects': ['cat-file', '--batch-all-objects', '--batch-check=%(objectname) %(objecttype) %(objectsize)'],
        'config': ['config', '--local', '--list'],
    }.items()}


def save(value):
    temp = STATE / 'receipt.json.tmp'
    temp.write_text(json.dumps(value, indent=2) + '\n')
    temp.replace(STATE / 'receipt.json')


def detach():
    assert (ENGINE / '.git').is_file() and not (ENGINE / '.git').is_symlink()
    common = Path(run(['git', '-C', ENGINE, 'rev-parse', '--path-format=absolute', '--git-common-dir']).decode().strip())
    private = Path(run(['git', '-C', ENGINE, 'rev-parse', '--absolute-git-dir']).decode().strip())
    assert common == PARENT / '.git' and private == common / 'worktrees/mimirelation-pi-engine'
    assert run(['git', '-C', ENGINE, 'branch', '--show-current']).strip() == b'pi-engine-test'
    assert run(['git', '-C', ENGINE, 'remote', 'get-url', 'origin']).decode().strip() == manage.REMOTE
    assert not (common / 'objects/info/alternates').exists() and not (common / 'shallow').exists()
    assert not list(common.rglob('*.lock')), 'Git metadata locked: inspect without replay'
    assert run(['git', '-C', ENGINE, 'config', '--get', 'core.bare']).strip() == b'false'
    assert not (common / 'commondir').exists() and not (common / 'config.worktree').exists()
    before = state(private, ENGINE)
    files_before = manifest(ENGINE)
    index_before = sha((private / 'index').read_bytes())
    link_before = (ENGINE / '.git').read_bytes()
    target = STATE / time.strftime('%Y%m%dT%H%M%SZ', time.gmtime())
    target.mkdir(mode=0o700)
    assert target.stat().st_dev == ENGINE.stat().st_dev
    # Copy every Git object, ref and existing local configuration; no shared alternates/hardlinks.
    shutil.copytree(common, target / 'git', symlinks=True, ignore=shutil.ignore_patterns('worktrees'))
    shutil.copytree(private, target / 'old-worktree-metadata', symlinks=True)
    (target / 'original.gitfile').write_bytes(link_before)
    for entry in private.iterdir():
        if entry.name in {'commondir', 'gitdir', 'locked'}:
            continue
        output = target / 'git' / entry.name
        if entry.is_dir():
            shutil.copytree(entry, output, dirs_exist_ok=True, symlinks=True)
        else:
            shutil.copy2(entry, output)
    # Full working files stay in place. This independent copy protects their uncommitted content.
    shutil.copytree(ENGINE, target / 'working-files', symlinks=True,
                    ignore=shutil.ignore_patterns('.git', *EXCLUDED))
    assert manifest(target / 'working-files') == files_before == manifest(ENGINE), 'Working files changed'
    assert not (target / 'git/commondir').exists() and not (target / 'git/objects/info/alternates').exists()
    assert state(target / 'git', target / 'working-files') == before
    command(target / 'git', target / 'working-files', 'fsck', '--full', '--strict')
    assert state(private, ENGINE) == before and sha((private / 'index').read_bytes()) == index_before
    (target / 'verification.json').write_text(json.dumps({'state': before, 'files': files_before}, indent=2) + '\n')
    raw = manage.run(['restic', '-r', manage.RESTIC, 'backup', '--json', '--tag', 'mimirelation-pi-engine-detach', target])
    ids = [json.loads(line)['snapshot_id'] for line in raw.splitlines()
           if line.startswith('{') and json.loads(line).get('message_type') == 'summary']
    assert len(ids) == 1
    receipt = {'phase': 'snapshot-created', 'snapshot': ids[0], 'preservation': str(target),
               'engine': str(ENGINE), 'oldCommonDir': str(common), 'branch': 'pi-engine-test'}
    save(receipt)
    with tempfile.TemporaryDirectory(prefix='mimirelation-engine-restore-') as directory:
        root = Path(directory)
        manage.run(['restic', '-r', manage.RESTIC, 'restore', ids[0], '--target', root])
        restored = root / str(target).lstrip('/')
        assert manifest(restored / 'working-files') == files_before
        assert state(restored / 'git', restored / 'working-files') == before
        command(restored / 'git', restored / 'working-files', 'fsck', '--full', '--strict')
    assert manifest(ENGINE) == files_before and state(private, ENGINE) == before
    assert sha((private / 'index').read_bytes()) == index_before
    assert (ENGINE / '.git').read_bytes() == link_before and not list(common.rglob('*.lock'))
    receipt['phase'] = 'restore-verified'
    save(receipt)
    # Both renames stay on the same volume. User working files and their open inodes never move.
    receipt['phase'] = 'switching-git'
    save(receipt)
    pointer_backup = target / 'live-original.gitfile'
    (ENGINE / '.git').rename(pointer_backup)
    try:
        (target / 'git').rename(ENGINE / '.git')
    except BaseException:
        pointer_backup.rename(ENGINE / '.git')
        receipt['phase'] = 'switch-refused-original-restored'
        save(receipt)
        raise
    assert state(ENGINE / '.git', ENGINE) == before
    assert manifest(ENGINE) == files_before
    assert sha((ENGINE / '.git/index').read_bytes()) == index_before
    assert run(['git', '-C', ENGINE, 'rev-parse', '--path-format=absolute', '--git-common-dir']).decode().strip() == str(ENGINE / '.git')
    command(ENGINE / '.git', ENGINE, 'fsck', '--full', '--strict')
    # Git prune does not identify the old registration when its gitdir target is
    # now a directory. Retire only this exact metadata entry, never its working files.
    assert (private / 'gitdir').read_text().strip() == str(ENGINE / '.git')
    parent_refs = run(['git', '-C', PARENT, 'for-each-ref', '--format=%(objectname) %(refname)'])
    retired = target / 'retired-parent-registration'
    assert not retired.exists() and not list(common.rglob('*.lock'))
    private.rename(retired)
    assert run(['git', '-C', PARENT, 'for-each-ref', '--format=%(objectname) %(refname)']) == parent_refs
    receipt['parentRegistrationMovedTo'] = str(retired)
    receipt.update(phase='complete', workingFilesUnchanged=True, indexUnchanged=True,
                   refsAndObjectsPreserved=True, restoreVerified=True, standalone=True,
                   fileCount=len(files_before), time=time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()))
    save(receipt)
    return receipt


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('phase', choices=['plan', 'apply', 'status'], nargs='?', default='plan')
    args = parser.parse_args()
    if args.phase == 'plan':
        print(json.dumps({'engine': str(ENGINE), 'parent': str(PARENT), 'replaceOnlyGitPointer': True,
                          'encryptedRestoreBeforeSwitch': True, 'deleteParentOrMirror': False}, indent=2))
        return
    os.umask(0o077)
    STATE.mkdir(parents=True, mode=0o700, exist_ok=True)
    with (STATE / 'operation.lock').open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if args.phase == 'status':
            result = json.loads((STATE / 'receipt.json').read_text())
        else:
            assert not (STATE / 'receipt.json').exists() and not any(p.is_dir() for p in STATE.iterdir()), 'Existing attempt: status only, never replay'
            result = detach()
        print(json.dumps(result, indent=2))


if __name__ == '__main__':
    main()
