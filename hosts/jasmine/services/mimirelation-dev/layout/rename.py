# Runs on Jasmine through layout/manage.py, which appends execute(payload, phase).
"""Rename /srv/mimirelation-dev/repo to /srv/mimirelation-dev/mimirelation, journaled and reversible."""
import base64
import fcntl
import hashlib
import json
import os
from pathlib import Path
import subprocess
import time

ROOT = Path('/srv/mimirelation-dev')
OLD = ROOT / 'repo'
NEW = ROOT / 'mimirelation'
STATE = Path('/var/lib/mimirelation-dev-layout')
JOURNAL = STATE / 'journal.json'
LOCK = '/run/jasmine-workspace-backup.lock'
BACKUP = '/opt/infra/mimirelation-dev/workspace-backup/workspace-backup.py'
PROOF = Path('/var/lib/mimirelation-workspace-backup/restore-proof.json')
TIMER = 'mimirelation-workspace-backup.timer'


def run(*args, check=True):
    return subprocess.run(args, check=check, capture_output=True, text=True).stdout.strip()


def journal(**update):
    data = json.loads(JOURNAL.read_text()) if JOURNAL.exists() else {}
    data.update(update, updated=time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()))
    temp = JOURNAL.with_suffix('.tmp')
    temp.write_text(json.dumps(data, indent=2) + '\n')
    temp.chmod(0o600)
    temp.replace(JOURNAL)
    return data


def git_state(path):
    status = subprocess.run(['git', '-C', str(path), 'status', '--porcelain=v1', '-z'],
                            check=True, capture_output=True).stdout
    return {'head': run('git', '-C', str(path), 'rev-parse', 'HEAD'),
            'statusSha256': hashlib.sha256(status).hexdigest()}


def working_directory():
    return run('systemctl', 'show', 'mimirelation', '-p', 'WorkingDirectory', '--value')


def healthy(timeout=120):
    checks = [['curl', '-fsS', '--max-time', '5', 'http://127.0.0.1:8170/api/health'],
              ['curl', '-fsS', '--max-time', '5', 'http://127.0.0.1:8181/health'],
              ['curl', '-fsS', '--max-time', '10', '-H', 'Host: host.tailnet.example',
               'http://127.0.0.1:5173/api/health']]
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if run('systemctl', 'is-active', 'mimirelation', check=False) == 'active' and all(
                subprocess.run(c, capture_output=True).returncode == 0 for c in checks):
            return True
        time.sleep(3)
    return False


def write_file(path, content, mode):
    path = Path(path)
    temp = path.with_name('.' + path.name + '.layout-tmp')
    temp.write_text(content)
    temp.chmod(mode)
    temp.replace(path)


def preflight(payload):
    assert run('hostname') == 'jasmine'
    assert OLD.is_dir() and not OLD.is_symlink() and (OLD / '.git').is_dir(), 'repo is not the real checkout'
    assert not NEW.exists() and not NEW.is_symlink(), 'mimirelation already exists'
    assert working_directory() == str(OLD), 'Service does not run from repo'
    assert run('systemctl', 'is-active', 'mimirelation-workspace-backup.service', check=False) != 'active'
    assert all(Path(p).parent.is_dir() for p in payload['files']), 'Missing destination directory'
    return {'gitBefore': git_state(OLD), 'servicePid': run('systemctl', 'show', 'mimirelation', '-p', 'MainPID', '--value'),
            'changedFiles': sorted(p for p, f in payload['files'].items()
                                   if not Path(p).exists() or Path(p).read_text() != f['content'])}


def restore(data):
    # Only reverses what this runner did: the directory swap and the declared files.
    run('systemctl', 'stop', 'mimirelation', check=False)
    if OLD.is_symlink() and os.readlink(OLD) == NEW.name and NEW.is_dir() and not NEW.is_symlink():
        OLD.unlink()
        NEW.rename(OLD)
    for path, saved in data.get('savedFiles', {}).items():
        if saved is None:
            Path(path).unlink(missing_ok=True)
        else:
            write_file(path, base64.b64decode(saved['content']).decode(), saved['mode'])
    run('systemctl', 'daemon-reload')
    run('systemctl', 'start', 'mimirelation')
    run('systemctl', 'start', TIMER, check=False)
    assert working_directory() == str(OLD) and healthy(), 'Rollback did not restore a healthy service'


def apply(payload):
    STATE.mkdir(mode=0o700, parents=True, exist_ok=True)
    if JOURNAL.exists():
        raise SystemExit('Journal exists; never replay apply. Use status, finish or rollback.')
    lock = open(LOCK, 'w')
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)  # No workspace backup may run during the swap.
    before = preflight(payload)
    saved = {}
    for path in payload['files']:
        p = Path(path)
        saved[path] = ({'content': base64.b64encode(p.read_bytes()).decode(), 'mode': p.stat().st_mode & 0o7777}
                       if p.exists() else None)
    data = journal(phase='started', sourceSha256=payload['sha256'], before=before, savedFiles=saved,
                   appliedAt=time.time(), appliedTicks=start_ticks('self'))
    try:
        run('systemctl', 'stop', TIMER)
        for path, f in payload['files'].items():
            write_file(path, f['content'], f['mode'])
        run('systemctl', 'stop', 'mimirelation')
        OLD.rename(NEW)
        OLD.symlink_to(NEW.name)  # Compatibility for shells and Pi opened before the rename.
        data = journal(phase='swapped')
        run('systemctl', 'daemon-reload')
        run('systemctl', 'start', 'mimirelation')
        assert healthy(), 'Service unhealthy after rename'
        assert working_directory() == str(NEW)
        assert git_state(NEW) == before['gitBefore'], 'Git HEAD or worktree changed during rename'
        data = journal(phase='service-verified')
        lock.close()
        run('/usr/bin/python3', BACKUP, '--verify-restore')
        proof = json.loads(PROOF.read_text())
        assert proof['restoreVerified'] and proof['gitHead'] == before['gitBefore']['head']
        run('systemctl', 'start', TIMER)
        data = journal(phase='complete', backupSnapshot=proof['snapshot'])
    except BaseException as error:
        journal(phase='rolling-back', error=type(error).__name__ + ': ' + str(error)[:300])
        restore(data)
        journal(phase='rolled-back')
        raise
    return {k: data[k] for k in ['phase', 'before', 'backupSnapshot']}


def start_ticks(pid):
    # Raw kernel start ticks: LXCFS virtualizes btime and uptime, not /proc/<pid>/stat.
    return int(Path('/proc', str(pid), 'stat').read_text().rsplit(')', 1)[1].split()[19])


def blockers(data):
    # Processes whose working directory was the checkout before the rename may still hold the repo path.
    # The service restarted during apply, so its main process is a valid post-rename reference.
    reference = data.get('appliedTicks') or start_ticks(run('systemctl', 'show', 'mimirelation', '-p', 'MainPID', '--value'))
    found = []
    for proc in Path('/proc').iterdir():
        if not proc.name.isdigit():
            continue
        try:
            cwd = (proc / 'cwd').resolve()
            if cwd.is_relative_to(NEW) and start_ticks(proc.name) < reference:
                found.append({'pid': int(proc.name), 'comm': (proc / 'comm').read_text().strip()})
        except (PermissionError, FileNotFoundError, ProcessLookupError):
            pass
    return sorted(found, key=lambda p: p['pid'])


def execute(payload, phase):
    data = json.loads(JOURNAL.read_text()) if JOURNAL.exists() else {}
    if phase == 'preflight':
        result = preflight(payload)
    elif phase == 'apply':
        result = apply(payload)
    elif phase == 'status':
        result = {k: v for k, v in data.items() if k != 'savedFiles'}
        if data.get('phase') == 'complete':
            result['compatLinkBlockers'] = blockers(data)
    elif phase == 'finish':
        assert data.get('phase') == 'complete'
        found = blockers(data)
        assert not found, 'Close these pre-rename processes first: ' + json.dumps(found)
        assert OLD.is_symlink() and os.readlink(OLD) == NEW.name
        OLD.unlink()
        result = journal(phase='finished')
        result.pop('savedFiles')
    elif phase == 'rollback':
        # Restores the files saved in the journal, independent of later source edits.
        assert data.get('phase') == 'complete'
        restore(data)
        result = journal(phase='rolled-back-by-owner')
        result.pop('savedFiles')
    print(json.dumps(result, indent=2))
