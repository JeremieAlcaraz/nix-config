#!/usr/bin/env python3
"""Jasmine infra#858: pinned, journaled path migration preserving running Pi panes.
Invoked only with an explicit payload assembled by manage.py. No automatic replay.
"""
import calendar
import fcntl
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import time
import urllib.request

OLD = Path('/srv/jasmine-pi-dev')
NEW = Path('/srv/mimirelation-dev')
OLD_TOOLS = Path('/opt/infra/jasmine-pi-dev')
NEW_TOOLS = Path('/opt/infra/mimirelation-dev')
STATE = Path('/var/lib/mimirelation-workspace-migration-858')
DROPIN = Path('/etc/systemd/system/mimirelation.service.d/90-remote-git-workspace.conf')
BACKUP_SCRIPT = Path('/usr/local/libexec/mimirelation-prepare-backup-source')
OLD_DROPIN_SHA256 = '30e54895f39f6aa5934b3082f19a6611884ee37c7909d78654a3a9300cd1fca0'


def run(*args):
    return subprocess.run(list(args), check=True, capture_output=True, text=True).stdout.strip()


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def journal(phase, **extra):
    p = STATE / 'receipt.json'
    before = json.loads(p.read_text()) if p.exists() else {}
    before.update(phase=phase, time=time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()), **extra)
    temp = p.with_suffix('.tmp')
    temp.write_text(json.dumps(before, indent=2) + '\n')
    temp.chmod(0o600)
    temp.replace(p)


def sessions():
    return json.loads(run('/root/.local/bin/tuios', 'ls', '--json'))


def describe():
    receipt = STATE / 'receipt.json'
    return {'journal': json.loads(receipt.read_text()) if receipt.exists() else None,
            'workingDirectory': run('systemctl', 'show', 'mimirelation', '-p', 'WorkingDirectory', '--value'),
            'active': run('systemctl', 'is-active', 'mimirelation'),
            'sessions': [{'name': s['name'], 'id': s['id'],
                          'windows': [w['id'] for w in s['windows']]} for s in sessions()]}


def preflight(payload):
    assert os.geteuid() == 0 and run('hostname') == 'jasmine'
    assert not STATE.exists(), 'Existing migration state: inspect status, never replay apply'
    assert OLD.is_dir() and not OLD.is_symlink() and not NEW.exists()
    assert OLD_TOOLS.is_dir() and not OLD_TOOLS.is_symlink() and not NEW_TOOLS.exists()
    assert not Path('/run/mimirelation-dev').exists()
    assert not Path('/run/jasmine-pi-dev').is_symlink()
    assert OLD.stat().st_mode & 0o777 == 0o710
    assert sha(DROPIN) == OLD_DROPIN_SHA256, 'Runtime drop-in drift'
    original = json.loads((OLD_TOOLS / 'cutover/plan.json').read_text())
    for name, expected in original['preservedDropins'].items():
        assert sha(DROPIN.parent / name) == expected, 'Secure profile drift: ' + name
    assert run('systemctl', 'show', 'mimirelation', '-p', 'WorkingDirectory', '--value') == str(OLD / 'repo')
    assert run('systemctl', 'is-active', 'jasmine-workspace-backup.timer') == 'active'
    proof = json.loads(Path('/var/lib/jasmine-workspace-backup/restore-proof.json').read_text())
    age = time.time() - calendar.timegm(time.strptime(proof['time'], '%Y-%m-%dT%H:%M:%SZ'))
    assert 0 <= age < 7200 and all(proof[k] is True for k in ['restoreVerified', 'uncommittedProofVerified', 'exclusionsVerified'])
    assert proof['gitHead'] == run('git', '-C', str(OLD / 'repo'), 'rev-parse', 'HEAD')
    found = [s for s in sessions() if s['name'] == 'mimirelation-dev']
    assert len(found) == 1 and not any(s['name'] == 'mimirelation' for s in sessions())
    assert run('systemctl', 'is-active', 'mimirelation') == 'active'
    files = payload['files']
    assert set(files) == set(payload['hashes'])
    for name, value in files.items():
        assert hashlib.sha256(value['content'].encode()).hexdigest() == payload['hashes'][name]
    assert all(p.is_relative_to(NEW) or p.is_relative_to(NEW_TOOLS) or str(p).startswith('/etc/systemd/system/mimirelation-workspace-backup.') or p == DROPIN or p == BACKUP_SCRIPT for p in map(Path, files))
    return {'session': found[0]['id'], 'windows': [w['id'] for w in found[0]['windows']],
            'gitHead': proof['gitHead'], 'backupSnapshot': proof['snapshot'],
            'secureDropins': original['preservedDropins']}


def apply(payload):
    before = preflight(payload)
    STATE.mkdir(mode=0o700)
    journal('prepared', before=before, sourceSha256=payload['sha256'])
    # Capture every overwritten file, including scripts and config, before the stop.
    saved = {}
    for name in payload['files']:
        target = Path(name)
        if target.is_relative_to(NEW):
            target = OLD / target.relative_to(NEW)
        elif target.is_relative_to(NEW_TOOLS):
            target = OLD_TOOLS / target.relative_to(NEW_TOOLS)
        if target.is_file():
            saved[name] = {'content': target.read_text(), 'mode': target.stat().st_mode & 0o777}
    (STATE / 'files.before.json').write_text(json.dumps(saved))
    run('systemctl', 'disable', '--now', 'jasmine-workspace-backup.timer')
    journal('stopping-service')
    run('systemctl', 'stop', 'mimirelation')
    assert run('systemctl', 'show', 'mimirelation', '-p', 'MainPID', '--value') == '0'
    journal('service-stopped')
    OLD.rename(NEW)
    OLD.symlink_to(NEW, target_is_directory=True)  # Existing Pi cwd / env remain valid.
    OLD_TOOLS.rename(NEW_TOOLS)
    OLD_TOOLS.symlink_to(NEW_TOOLS, target_is_directory=True)
    old_run, new_run = Path('/run/jasmine-pi-dev'), Path('/run/mimirelation-dev')
    if old_run.exists():
        assert not old_run.is_symlink() and not new_run.exists()
        old_run.rename(new_run)
        old_run.symlink_to(new_run, target_is_directory=True)
    else:
        new_run.mkdir(mode=0o700)
    journal('paths-moved')
    for name, value in payload['files'].items():
        target = Path(name)
        target.parent.mkdir(parents=True, exist_ok=True)
        temp = target.with_suffix(target.suffix + '.858-new')
        temp.write_text(value['content'])
        temp.chmod(value['mode'])
        temp.replace(target)
    run('/root/.local/bin/tuios', 'call', 'rename-session', json.dumps({'session': 'mimirelation-dev', 'name': 'mimirelation'}))
    journal('session-renamed')
    run('systemctl', 'daemon-reload')
    journal('starting-service')
    run('systemctl', 'start', 'mimirelation')
    for _ in range(40):
        try:
            with urllib.request.urlopen('http://127.0.0.1:8170/api/health', timeout=2) as response:
                assert response.status == 200
            with urllib.request.urlopen('http://127.0.0.1:5173/', timeout=2) as response:
                assert response.status == 200
            break
        except (OSError, AssertionError):
            time.sleep(1)
    else:
        raise RuntimeError('Service health did not pass; inspect journal, no automatic rollback')
    journal('awaiting-backup-and-browser')
    return check(payload)


def recover_rename(payload):
    # One explicit recovery for the recorded CLI refusal; never replay the path move.
    receipt = json.loads((STATE / 'receipt.json').read_text())
    assert receipt['phase'] == 'paths-moved'
    assert receipt['sourceSha256'] == '4e0d302f91c06d749d1bd777c0e707c3afdc4999046219a5a4cb4314ee708d5f'
    assert OLD.resolve() == NEW and OLD_TOOLS.resolve() == NEW_TOOLS
    for name, want in payload['hashes'].items():
        assert sha(Path(name)) == want, 'Installed files changed; recovery refused'
    found = [s for s in sessions() if s['name'] == 'mimirelation-dev']
    assert len(found) == 1 and found[0]['id'] == receipt['before']['session']
    assert [w['id'] for w in found[0]['windows']] == receipt['before']['windows']
    assert run('systemctl', 'show', 'mimirelation', '-p', 'WorkingDirectory', '--value') == str(NEW / 'repo')
    assert run('systemctl', 'is-active', 'mimirelation') == 'active'
    run('/root/.local/bin/tuios', 'call', 'rename-session', json.dumps({'session': 'mimirelation-dev', 'name': 'mimirelation'}))
    journal('awaiting-backup-and-browser', originalSourceSha256=receipt['sourceSha256'], sourceSha256=payload['sha256'],
            recovery='Verified existing paths/files, used documented rename-session control verb; no path or service replay')
    return check(payload)


def check(payload):
    receipt = json.loads((STATE / 'receipt.json').read_text())
    # The recorded recovery source remains immutable. This audited checker correction
    # changes only how the service's mount namespace is inspected; deployed file hashes
    # are still all required to match below.
    assert receipt['sourceSha256'] in [payload['sha256'], '22900d3699ebebb2cbf8d740f22cb1d3b0847ccde76c80c303f05b90432b58c5'], 'Source drift after apply'
    assert OLD.is_symlink() and OLD.resolve() == NEW and OLD_TOOLS.resolve() == NEW_TOOLS
    assert NEW.stat().st_mode & 0o777 == 0o710
    assert run('systemctl', 'show', 'mimirelation', '-p', 'WorkingDirectory', '--value') == str(NEW / 'repo')
    assert run('systemctl', 'is-active', 'mimirelation') == 'active'
    for name, want in receipt['before']['secureDropins'].items():
        assert sha(DROPIN.parent / name) == want
    for name, want in payload['hashes'].items():
        assert sha(Path(name)) == want, 'Installed source drift: ' + name
    found = [s for s in sessions() if s['name'] == 'mimirelation']
    assert len(found) == 1 and found[0]['id'] == receipt['before']['session']
    assert [w['id'] for w in found[0]['windows']] == receipt['before']['windows'], 'Existing panes changed'
    assert run('git', '-C', str(NEW / 'repo'), 'rev-parse', 'HEAD') == receipt['before']['gitHead']
    # Verify actual service credentials cannot read Git internals or Pi state.
    pid = run('systemctl', 'show', 'mimirelation', '-p', 'MainPID', '--value')
    for path in [NEW / 'repo/.git/config', NEW / 'profile', NEW / 'sessions']:
        assert subprocess.run(['nsenter', '-t', pid, '-m', '--', 'runuser', '-u', 'mimirelation', '--', 'test', '-r', str(path)]).returncode != 0
    return describe()


def finish(payload, proof):
    check(payload)
    assert proof['browserVerified'] is True and proof['identityStatus'] == 200
    assert proof['origin'] == 'https://host.tailnet.example'
    backup = json.loads(Path('/var/lib/mimirelation-workspace-backup/restore-proof.json').read_text())
    assert all(backup[k] is True for k in ['restoreVerified', 'uncommittedProofVerified', 'exclusionsVerified'])
    assert backup['gitHead'] == run('git', '-C', str(NEW / 'repo'), 'rev-parse', 'HEAD')
    assert run('systemctl', 'is-active', 'mimirelation-workspace-backup.timer') == 'active'
    journal('complete', browserProof=proof, backupProof=backup)
    return describe()


def rollback(payload):
    # Explicit operator-only rollback; never restore a database or delete a copy.
    receipt = json.loads((STATE / 'receipt.json').read_text())
    assert receipt['phase'] in ['awaiting-backup-and-browser', 'complete'], 'Partial phase requires explicit inspection'
    check(payload)
    journal('rollback-started')
    run('systemctl', 'disable', '--now', 'mimirelation-workspace-backup.timer')
    run('systemctl', 'stop', 'mimirelation')
    assert OLD.is_symlink() and OLD_TOOLS.is_symlink()
    OLD.unlink()
    NEW.rename(OLD)
    OLD_TOOLS.unlink()
    NEW_TOOLS.rename(OLD_TOOLS)
    for name, value in json.loads((STATE / 'files.before.json').read_text()).items():
        target = Path(name)
        if target.is_relative_to(NEW):
            target = OLD / target.relative_to(NEW)
        elif target.is_relative_to(NEW_TOOLS):
            target = OLD_TOOLS / target.relative_to(NEW_TOOLS)
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(value['content'])
        target.chmod(value['mode'])
    # Preserve a reverse alias so panes started since the migration still resolve.
    NEW.symlink_to(OLD, target_is_directory=True)
    NEW_TOOLS.symlink_to(OLD_TOOLS, target_is_directory=True)
    run('/root/.local/bin/tuios', 'call', 'rename-session', json.dumps({'session': 'mimirelation', 'name': 'mimirelation-dev'}))
    run('systemctl', 'daemon-reload')
    run('systemctl', 'start', 'mimirelation')
    run('systemctl', 'enable', '--now', 'jasmine-workspace-backup.timer')
    journal('rolled-back')
    return describe()


def execute(payload, phase, proof=None):
    assert os.geteuid() == 0 and run('hostname') == 'jasmine'
    os.umask(0o077)
    # Same lock as the historical backup runner prevents a snapshot/path race.
    with open('/run/jasmine-workspace-backup.lock', 'a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if phase == 'preflight':
            result = preflight(payload)
        elif phase == 'apply':
            result = apply(payload)
        elif phase == 'recover-rename':
            result = recover_rename(payload)
        elif phase == 'check':
            result = check(payload)
        elif phase == 'finish':
            result = finish(payload, proof)
        elif phase == 'rollback':
            result = rollback(payload)
        else:
            result = describe()
    print(json.dumps(result, indent=2))
