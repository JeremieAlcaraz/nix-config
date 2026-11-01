#!/usr/bin/env python3
"""One-shot, owner-approved adoption of the existing Jasmine pi-engine checkout.

No branch reset, source checkout, dependency install or production restart.
Keep the independent Git directory as evidence. A partial operation is status-only:
do not replay --apply or automatically roll back after a failure.
"""
import argparse
import fcntl
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import tempfile
import time

ROOT = Path('/srv/mimirelation-dev')
MAIN = ROOT / 'mimirelation'
EXPERIMENT = ROOT / 'mimirelation.pi-engine'
STATE = Path('/var/lib/mimirelation-workspace-backup/pi-engine-worktree-conversion')
EXPECTED_HEAD = '25cc4a1e21564540c3d2e7fe91de350e9d10dbc7'
BRANCH = 'refs/heads/pi-engine-test'
EXCLUDED = {'.git', 'node_modules', 'dist', '.cache', '.bin', 'pb_data',
            'secrets', '_secrets', '.ssh', '.gnupg'}
GIT_ENV = {**os.environ, 'GIT_OPTIONAL_LOCKS': '0'}


def run(args, **kwargs):
    return subprocess.run(args, check=True, capture_output=True, **kwargs).stdout


def git(root, *args):
    return run(['git', '-c', 'core.hooksPath=/dev/null', '-c', 'gc.auto=0',
                '-c', 'maintenance.auto=false', '-C', str(root), *args], env=GIT_ENV)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def refs(root):
    return dict(line.split(' ', 1) for line in
                git(root, 'for-each-ref', '--format=%(refname) %(objectname)').decode().splitlines())


def file_graph(root, excluded=EXCLUDED):
    result = {}
    for current, dirs, names in os.walk(root, followlinks=False):
        dirs[:] = sorted(d for d in dirs if d not in excluded)
        for name in sorted(names + [d for d in dirs if (Path(current) / d).is_symlink()]):
            if name in excluded:
                continue
            path = Path(current) / name
            mode = path.lstat().st_mode
            if stat.S_ISREG(mode) or stat.S_ISLNK(mode):
                result[str(path.relative_to(root))] = {
                    'mode': stat.S_IMODE(mode),
                    'sha256': digest(('link:' + os.readlink(path)).encode()
                                     if path.is_symlink() else path.read_bytes())}
    return result


def git_state(root):
    admin = Path(git(root, 'rev-parse', '--absolute-git-dir').decode().strip())
    return {
        'head': git(root, 'rev-parse', 'HEAD').decode().strip(),
        'branch': git(root, 'symbolic-ref', 'HEAD').decode().strip(),
        'index': digest((admin / 'index').read_bytes()),
        'status': digest(git(root, 'status', '--porcelain=v1', '-z')),
        'staged': digest(git(root, 'diff', '--cached', '--binary', '--no-ext-diff', '--no-textconv')),
        'unstaged': digest(git(root, 'diff', '--binary', '--no-ext-diff', '--no-textconv')),
    }


def preflight(main, experiment):
    assert (main / '.git').is_dir() and not (main / '.git').is_symlink()
    assert (experiment / '.git').is_dir() and not (experiment / '.git').is_symlink()
    assert git_state(experiment)['branch'] == BRANCH
    assert git(main, 'rev-parse', 'HEAD') == git(experiment, 'rev-parse', 'HEAD')
    assert git(main, 'remote', 'get-url', 'origin') == git(experiment, 'remote', 'get-url', 'origin')
    a, b = refs(main), refs(experiment)
    assert all(k not in a or a[k] == value for k, value in b.items()), 'Ref conflict'
    assert len(git(main, 'worktree', 'list', '--porcelain').split(b'worktree ')) == 2
    for root in (main, experiment):
        admin = root / '.git'
        assert not list(admin.rglob('*.lock')), 'Git lock present'
        for name in ('MERGE_HEAD', 'CHERRY_PICK_HEAD', 'REVERT_HEAD', 'rebase-merge',
                     'rebase-apply', 'sequencer', 'modules', 'worktrees', 'shallow'):
            assert not (admin / name).exists(), 'Unsupported Git state'
        assert not (admin / 'objects/info/alternates').exists(), 'External object store'
    journals = experiment / '.git/pi-checkpoint-local'
    assert not (journals / 'active.lock').exists() and not (journals / 'acquire.lock').exists()
    for path in journals.glob('*.json'):
        data = json.loads(path.read_text())
        assert data['version'] == 1 and data['transaction'] is None
        assert data['root'] in (str(experiment), '~/code/mimirelation',
                                '~/code/mimirelation-pi-engine')
        for record in data['records'] + data['redo']:
            for phase in ('before', 'after'):
                state = record.get(phase)
                if state:
                    for key in ('tree', 'indexTree'):
                        if state.get(key):
                            git(experiment, 'cat-file', '-e', state[key])
    return {'main': git_state(main), 'experiment': git_state(experiment),
            'mainFiles': file_graph(main), 'experimentFiles': file_graph(experiment),
            'mainRefs': a, 'experimentRefs': b,
            'originalGitFiles': file_graph(experiment / '.git', excluded=set())}


def adopt(main, experiment, state, before, journal):
    """Called only after an encrypted backup and isolated restore have passed."""
    assert git_state(main) == before['main']
    assert git_state(experiment) == before['experiment']
    assert refs(main) == before['mainRefs'] and refs(experiment) == before['experimentRefs']
    assert file_graph(main) == before['mainFiles']
    assert file_graph(experiment) == before['experimentFiles']
    original = state / 'original.git'
    registration = main.parent / '.pi-engine-worktree-registration'
    assert not original.exists() and not registration.exists()
    added = {k: value for k, value in before['experimentRefs'].items()
             if k not in before['mainRefs']}
    journal('importing-refs', importedRefs=len(added))
    # Atomic reference import; no updates to any pre-existing reference.
    git(main, 'fetch', '--atomic', '--no-tags', '--no-write-fetch-head',
        '--no-recurse-submodules', str(experiment), *[f'{k}:{k}' for k in added])
    assert refs(main) == {**before['mainRefs'], **before['experimentRefs']}
    journal('registering-worktree')
    # No checkout and no post-checkout hooks: source files are never overwritten.
    git(main, 'worktree', 'add', '--no-checkout', str(registration),
        BRANCH.removeprefix('refs/heads/'))
    private = Path(git(registration, 'rev-parse', '--absolute-git-dir').decode().strip())
    journal('registered', privateGit=str(private))
    # A manual worktree move is supported by `git worktree repair`. Only the
    # registration's gitfile moves; the existing working directory stays in place.
    (experiment / '.git').rename(original)
    journal('original-git-preserved', originalGit=str(original))
    (registration / '.git').rename(experiment / '.git')
    registration.rmdir()
    git(main, 'worktree', 'repair', str(experiment))
    for name in ('index', 'ORIG_HEAD', 'FETCH_HEAD', 'COMMIT_EDITMSG'):
        if (original / name).is_file():
            shutil.copy2(original / name, private / name)
    if (original / 'logs/HEAD').exists():
        (private / 'logs').mkdir(exist_ok=True)
        shutil.copy2(original / 'logs/HEAD', private / 'logs/HEAD')
    if (original / 'pi-checkpoint-local').exists():
        shutil.copytree(original / 'pi-checkpoint-local', private / 'pi-checkpoint-local')
    rebased = 0
    for path in (private / 'pi-checkpoint-local').glob('*.json'):
        data = json.loads(path.read_text())
        if data['root'] != str(experiment):
            data['root'] = str(experiment)
            path.write_text(json.dumps(data, ensure_ascii=False, indent=2) + '\n')
            rebased += 1
    journal('linked', privateGit=str(private), checkpointRootsRebased=rebased)
    assert file_graph(original, excluded=set()) == before['originalGitFiles']
    assert git_state(main) == before['main']
    assert git_state(experiment) == before['experiment']
    assert file_graph(main) == before['mainFiles']
    assert file_graph(experiment) == before['experimentFiles']
    assert Path(git(main, 'rev-parse', '--git-common-dir').decode().strip()) == Path('.git')
    common = Path(git(experiment, 'rev-parse', '--git-common-dir').decode().strip()).resolve()
    assert common == main.resolve() / '.git'
    for root in (main, experiment):
        git(root, 'fsck', '--full', '--no-reflogs')
    for key, value in before['experimentRefs'].items():
        assert refs(experiment)[key] == value
    for path in (private / 'pi-checkpoint-local').glob('*.json'):
        current = json.loads(path.read_text())
        old = json.loads((original / 'pi-checkpoint-local' / path.name).read_text())
        old['root'] = str(experiment)
        assert current == old
    journal('git-verified', privateGit=str(private))
    return private


def load_backup():
    path = Path('/opt/infra/mimirelation-dev/workspace-backup/workspace-backup.py')
    spec = importlib.util.spec_from_file_location('workspace_backup', path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def backup_and_restore(backup, phase, before, journal, linked=False):
    graph = backup.manifest()
    args = ['backup', '--json', '--host', 'jasmine', '--tag', 'pi-engine-worktree-' + phase]
    for pattern in backup.C['exclude_directories'] + backup.C['exclude_files']:
        args += ['--exclude', pattern]
    raw = backup.restic(*args, *backup.C['sources'])
    summaries = [json.loads(line) for line in raw.splitlines() if line.startswith('{')]
    snapshots = [row['snapshot_id'] for row in summaries if row.get('snapshot_id')]
    assert len(snapshots) == 1 and backup.manifest() == graph
    snapshot = snapshots[0]
    with tempfile.TemporaryDirectory(prefix='pi-engine-link-restore-', dir='/var/tmp') as temp:
        restored = Path(temp)
        backup.restic('restore', snapshot, '--target', str(restored))
        assert backup.manifest(restored) == graph
        backup.verify_restored_exclusions(restored)
        a = restored / str(MAIN).lstrip('/')
        b = restored / str(EXPERIMENT).lstrip('/')
        if linked:
            private_name = Path(git(EXPERIMENT, 'rev-parse', '--absolute-git-dir').decode().strip()).name
            admin = a / '.git/worktrees' / private_name
            # Rewrite BOTH pointers in the isolated copy before any Git command
            # runs there. An absolute restored gitfile must never reach live Git.
            (b / '.git').write_text('gitdir: ' + str(admin) + '\n')
            (admin / 'gitdir').write_text(str(b / '.git') + '\n')
            assert (admin / 'commondir').read_text().strip() == '../..'
            git(a, 'worktree', 'repair', str(b))
        assert git_state(a) == before['main']
        assert git_state(b) == before['experiment']
        assert file_graph(a) == before['mainFiles']
        assert file_graph(b) == before['experimentFiles']
        git(a, 'fsck', '--full', '--no-reflogs')
        git(b, 'fsck', '--full', '--no-reflogs')
        assert all(refs(b)[key] == value for key, value in before['experimentRefs'].items())
        if linked:
            assert Path(git(b, 'rev-parse', '--git-common-dir').decode().strip()).resolve() == a.resolve() / '.git'
        assert backup.manifest() == graph, 'Restore changed live workspace'
    journal(phase + '-restore-verified', **{phase + 'Snapshot': snapshot})
    return snapshot


def service_state(name):
    return run(['systemctl', 'show', name, '--property=ActiveState,MainPID']).decode()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--apply', action='store_true')
    options = parser.parse_args()
    assert os.geteuid() == 0 and os.uname().nodename == 'jasmine'
    assert not any(os.environ.get(k) for k in ('GIT_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE'))
    os.umask(0o077)
    before = preflight(MAIN, EXPERIMENT)
    assert before['main']['head'] == EXPECTED_HEAD
    if not options.apply:
        print(json.dumps({'phase': 'preflight', 'head': EXPECTED_HEAD,
                          'refsToImport': len(set(before['experimentRefs']) - set(before['mainRefs'])),
                          'files': len(before['experimentFiles']), 'journals': 3}))
        return
    STATE.mkdir(parents=True, mode=0o700, exist_ok=True)
    receipt = STATE / 'receipt.json'
    assert not receipt.exists(), 'Operation already attempted: inspect receipt; never replay'
    data = {'main': str(MAIN), 'experiment': str(EXPERIMENT), 'started': time.time()}
    def journal(phase, **facts):
        data.update(phase=phase, **facts)
        data.setdefault('history', []).append({'phase': phase, 'time': time.time()})
        temp = receipt.with_suffix('.tmp')
        temp.write_text(json.dumps(data, indent=2) + '\n')
        temp.replace(receipt)
    journal('preflight')
    (STATE / 'before.json').write_text(json.dumps(before, indent=2) + '\n')
    canonical = service_state('mimirelation.service')
    assert 'ActiveState=active' in canonical
    demo_was_active = 'ActiveState=active' in service_state('mimirelation-pi-engine-demo.service')
    timer_active = run(['systemctl', 'is-active', 'mimirelation-workspace-backup.timer']).strip() == b'active'
    if timer_active:
        run(['systemctl', 'stop', 'mimirelation-workspace-backup.timer'])
    try:
        with open('/run/jasmine-workspace-backup.lock', 'a') as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            backup = load_backup()
            backup_and_restore(backup, 'before', before, journal)
            # No running Pi/shell may retain the old Git directory. Only this
            # known demo is allowed and is stopped after the verified backup.
            if demo_was_active:
                run(['systemctl', 'stop', 'mimirelation-pi-engine-demo.service'])
                journal('demo-stopped')
            for entry in Path('/proc').iterdir():
                if not entry.name.isdecimal() or int(entry.name) == os.getpid():
                    continue
                try:
                    cwd = os.readlink(entry / 'cwd')
                except OSError:
                    continue
                assert cwd != str(EXPERIMENT) and not cwd.startswith(str(EXPERIMENT) + '/'), 'Active process'
            adopt(MAIN, EXPERIMENT, STATE, before, journal)
            backup_and_restore(backup, 'after', before, journal, linked=True)
            if demo_was_active:
                run(['systemctl', 'start', 'mimirelation-pi-engine-demo.service'])
                assert 'ActiveState=active' in service_state('mimirelation-pi-engine-demo.service')
                run(['curl', '--fail', '--silent', '--retry', '5', '--retry-connrefused',
                     '--retry-delay', '1', '--max-time', '3', 'http://127.0.0.1:8791/'])
            assert service_state('mimirelation.service') == canonical
            journal('complete', canonicalServiceUnchanged=True, demoActive=demo_was_active)
    except Exception as error:
        journal(data['phase'], failed=True, errorType=type(error).__name__)
        raise
    finally:
        if timer_active:
            run(['systemctl', 'start', 'mimirelation-workspace-backup.timer'])
    print(json.dumps(data))


if __name__ == '__main__':
    main()
