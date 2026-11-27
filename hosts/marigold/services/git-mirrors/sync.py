#!/usr/bin/env python3
"""Discover existing bare Git mirrors and fetch them without backup or full scans."""
import argparse
import fcntl
import json
import os
from pathlib import Path
import plistlib
import shutil
import signal
import subprocess
import sys
import time

HERE = Path(__file__).resolve().parent
STATE = Path.home() / '.local/state/infra/git-mirrors'
LABEL = 'com.jeremiealcaraz.git-mirrors'
OLD_LABEL = 'com.jeremiealcaraz.mimirelation-git-mirror'


class GitFailure(Exception):
    pass


def environment():
    env = dict(os.environ)
    env.update(PATH='/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin',
               GIT_TERMINAL_PROMPT='0',
               GIT_SSH_COMMAND='ssh -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=10 -o ServerAliveCountMax=2')
    if not env.get('SSH_AUTH_SOCK') and sys.platform == 'darwin':
        result = subprocess.run(['/bin/launchctl', 'getenv', 'SSH_AUTH_SOCK'],
                                capture_output=True, text=True, timeout=5)
        if result.returncode == 0 and result.stdout.strip():
            env['SSH_AUTH_SOCK'] = result.stdout.strip()
    return env


def git(path, *args, timeout=60):
    command = ['git', '--git-dir=' + str(path), '-c', 'core.hooksPath=/dev/null',
               '-c', 'gc.auto=0', '-c', 'maintenance.auto=false',
               '-c', 'protocol.allow=never', '-c', 'protocol.ssh.allow=always',
               '-c', 'protocol.https.allow=always', '-c', 'protocol.file.allow=always', *args]
    process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                               text=True, env=environment(), start_new_session=True)
    try:
        out, error = process.communicate(timeout=timeout)
    except subprocess.TimeoutExpired:
        os.killpg(process.pid, signal.SIGKILL)
        process.communicate()
        raise GitFailure('timeout') from None
    if process.returncode:
        # Never log URLs, credential helper output or raw remote errors.
        raise GitFailure('ssh-auth' if 'Permission denied (publickey' in error else 'git-exit-' + str(process.returncode))
    return out.strip()


def discover(root):
    if not root.is_dir() or root.is_symlink():
        raise ValueError('Mirror root missing or symlinked')
    mirrors = []
    for current, directories, _ in os.walk(root, followlinks=False):
        path = Path(current)
        if path != root and path.name.endswith('.git'):
            mirrors.append(path)
            directories[:] = []
        else:
            directories[:] = sorted(d for d in directories if not d.startswith('.')
                                    and not (path / d).is_symlink())
    return sorted(mirrors)


def sync_one(path, timeout=60):
    if path.is_symlink() or path.stat().st_uid != os.getuid():
        raise GitFailure('unsafe-path')
    if git(path, 'rev-parse', '--is-bare-repository', timeout=timeout) != 'true':
        raise GitFailure('not-bare')
    config = {}
    for item in git(path, 'config', '--local', '--null', '--list', timeout=timeout).split('\0'):
        if item:
            key, _, value = item.partition('\n')
            config.setdefault(key.lower(), []).append(value)
    if config.get('remote.origin.mirror') != ['true']:
        raise GitFailure('not-a-mirror')
    if config.get('remote.origin.fetch') != ['+refs/*:refs/*']:
        raise GitFailure('unexpected-refspec')
    if any(key == 'extensions.partialclone' or key.endswith('.partialclonefilter') or
           (key.endswith('.promisor') and any(v.lower() not in ('false', 'no', 'off', '0') for v in values))
           for key, values in config.items()):
        raise GitFailure('partial-clone')
    if (path / 'shallow').exists() or (path / 'objects/info/alternates').exists():
        raise GitFailure('incomplete-or-shared-object-store')
    git(path, 'config', '--local', 'remote.origin.pushurl', 'disabled://read-only-mirror', timeout=timeout)
    git(path, 'fetch', '--quiet', '--atomic', '--prune', '--no-recurse-submodules', 'origin', timeout=timeout)


def sync_all(root, timeout=60):
    results = []
    started = time.monotonic()
    for path in discover(root):
        entry = {'mirror': str(path.relative_to(root))}
        before = time.monotonic()
        try:
            sync_one(path, timeout)
            entry['status'] = 'ok'
        except (GitFailure, OSError) as error:
            entry.update(status='failed', error=str(error) if isinstance(error, GitFailure) else type(error).__name__)
        entry['seconds'] = round(time.monotonic() - before, 3)
        results.append(entry)
    return {'time': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()), 'root': str(root),
            'seconds': round(time.monotonic() - started, 3), 'mirrors': results,
            'ok': all(entry['status'] == 'ok' for entry in results)}


def install(config):
    subprocess.run([sys.executable, str(HERE.parent / 'todoux/manage.py'),
                    'guard-legacy', '--label', LABEL], check=True)
    domain = 'gui/' + str(os.getuid())
    agents = Path.home() / 'Library/LaunchAgents'
    agents.mkdir(parents=True, exist_ok=True)
    # Do not kill an in-flight legacy backup/fetch. Its lock must be free first.
    old_state = Path.home() / '.local/state/infra/mimirelation-git-mirror'
    old_state.mkdir(parents=True, exist_ok=True)
    with (old_state / 'operation.lock').open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        old = agents / (OLD_LABEL + '.plist')
        if subprocess.run(['launchctl', 'print', domain + '/' + OLD_LABEL], capture_output=True).returncode == 0:
            subprocess.run(['launchctl', 'bootout', domain + '/' + OLD_LABEL], check=True, capture_output=True)
        if old.exists():
            retired = STATE / (OLD_LABEL + '.' + str(time.time_ns()) + '.retired.plist')
            old.rename(retired)
    logs = Path.home() / '.local/log/git-mirrors'
    logs.mkdir(parents=True, exist_ok=True)
    data = plistlib.loads((HERE / 'launchagent.plist').read_bytes())
    data['ProgramArguments'] = [shutil.which('python3'), str(HERE / 'sync.py'), 'sync']
    assert data['ProgramArguments'][0]
    data['StartInterval'] = config['interval_seconds']
    data['StandardOutPath'] = str(logs / 'sync.log')
    data['StandardErrorPath'] = str(logs / 'error.log')
    target = agents / (LABEL + '.plist')
    temporary = target.with_suffix('.plist.tmp')
    temporary.write_bytes(plistlib.dumps(data))
    temporary.chmod(0o600)
    temporary.replace(target)
    if subprocess.run(['launchctl', 'print', domain + '/' + LABEL], capture_output=True).returncode == 0:
        subprocess.run(['launchctl', 'bootout', domain + '/' + LABEL], check=True, capture_output=True)
    subprocess.run(['launchctl', 'bootstrap', domain, str(target)], check=True, capture_output=True)
    return {'installed': str(target), 'intervalSeconds': config['interval_seconds'], 'legacyDisabled': True}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('phase', choices=['plan', 'sync', 'install', 'status'], nargs='?', default='plan')
    args = parser.parse_args()
    config = json.loads((HERE / 'config.json').read_text())
    assert 300 <= config['interval_seconds'] <= 86400 and 5 <= config['timeout_seconds'] <= 300
    root = Path(config['root']).expanduser()
    if args.phase == 'plan':
        print(json.dumps(dict(config, mirrors=[str(p.relative_to(root)) for p in discover(root)], restic=False), indent=2))
        return
    os.umask(0o077)
    STATE.mkdir(parents=True, exist_ok=True)
    with (STATE / 'operation.lock').open('a') as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            print(json.dumps({'skipped': 'already-running'}))
            return
        if args.phase == 'sync':
            result = sync_all(root, config['timeout_seconds'])
            temporary = STATE / 'last-run.json.tmp'
            temporary.write_text(json.dumps(result, indent=2) + '\n')
            temporary.replace(STATE / 'last-run.json')
        elif args.phase == 'install':
            result = install(config)
        else:
            result = json.loads((STATE / 'last-run.json').read_text())
        print(json.dumps(result, indent=2))
        if result.get('ok') is False:
            raise SystemExit(1)


if __name__ == '__main__':
    main()
