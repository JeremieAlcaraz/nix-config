#!/usr/bin/env python3
"""Fixed Jasmine cutover; bounded phases, no automatic replay or DB restore."""
import argparse
import calendar
import hashlib
import json
import os
from pathlib import Path
import pwd
import subprocess
import tempfile
import time
import urllib.request

HERE = Path(__file__).resolve().parent
PLAN = json.loads((HERE / 'plan.json').read_text())
SOURCES = json.loads((HERE / 'source.json').read_text())
OLD = Path('/srv/mimirelation/repo')
NEW = Path('/srv/jasmine-pi-dev/repo')
STATE = Path('/var/lib/jasmine-workspace-cutover')
JOURNAL = STATE / 'receipt.json'
DROPIN = Path('/etc/systemd/system/mimirelation.service.d/90-remote-git-workspace.conf')
UNIT = 'mimirelation.service'
BACKUP_SCRIPT = Path('/usr/local/libexec/mimirelation-prepare-backup-source')


def run(args, **kw):
    return subprocess.run(args, check=True, capture_output=True, text=True, **kw).stdout


def prop(name):
    return run(['systemctl', 'show', UNIT, '--property=' + name, '--value']).strip()


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def document():
    return json.loads(JOURNAL.read_text()) if JOURNAL.exists() else None


def save(doc, phase):
    doc['phase'] = phase
    doc['updatedAt'] = time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())
    STATE.mkdir(mode=0o700, parents=True, exist_ok=True)
    temp = JOURNAL.with_suffix('.tmp')
    temp.write_text(json.dumps(doc, indent=2) + '\n')
    temp.chmod(0o600)
    temp.replace(JOURNAL)


def health():
    for port, route in [(5173, '/'), (5173, '/api/health'), (8170, '/api/health'), (8181, '/health'), (8190, '/api/health')]:
        request = urllib.request.Request('http://127.0.0.1:' + str(port) + route,
                                         headers={'Host': 'host.tailnet.example'})
        with urllib.request.urlopen(request, timeout=4) as response:
            assert response.status == 200


def check_source(root):
    for name, expected in SOURCES.items():
        path = root / name
        assert path.is_file() and sha(path) == expected, 'Source parity refused: ' + name


def preflight():
    assert os.geteuid() == 0 and run(['hostname']).strip() == 'jasmine'
    assert PLAN['host'] == 'jasmine' and PLAN['ctid'] == 157
    assert hashlib.sha256((HERE / 'source.json').read_bytes()).hexdigest() == PLAN['sourceSha256']
    assert run(['git', '-C', str(NEW), 'rev-parse', 'HEAD']).strip() == PLAN['gitHead']
    assert not run(['git', '-C', str(NEW), 'status', '--porcelain']), 'Unreviewed workspace changes'
    assert prop('WorkingDirectory') == str(OLD) and prop('User') == prop('Group') == 'mimirelation'
    assert prop('ActiveState') == 'active' and not DROPIN.exists()
    assert not JOURNAL.exists(), 'Existing cutover journal: status only, no replay'
    for name, expected in PLAN['preservedDropins'].items():
        assert sha(DROPIN.parent / name) == expected, 'Preserved profile drift'
    assert sorted(p.name for p in DROPIN.parent.glob('*.conf')) == sorted(PLAN['preservedDropins'])
    assert sha(BACKUP_SCRIPT) == PLAN['previousBackupScriptSha256']
    check_source(OLD)
    check_source(NEW)
    proof = json.loads(Path('/var/lib/jasmine-workspace-backup/restore-proof.json').read_text())
    assert proof['restoreVerified'] and proof['uncommittedProofVerified'] and proof['exclusionsVerified'] and proof['gitHead'] == PLAN['gitHead']
    age = time.time() - calendar.timegm(time.strptime(proof['time'], '%Y-%m-%dT%H:%M:%SZ'))
    assert 0 <= age < 7200, 'Restore proof must be less than two hours old'
    assert run(['systemctl', 'is-active', 'jasmine-workspace-backup.timer']).strip() == 'active'
    health()
    print(json.dumps({'preflight': 'passed', 'sourceFiles': len(SOURCES), 'gitHead': PLAN['gitHead'],
                      'backupSnapshot': proof['snapshot'], 'workingDirectory': str(OLD)}))


def probe():
    # Exercise mount support inside the unprivileged LXC without touching the app unit.
    assert run(['hostname']).strip() == 'jasmine'
    before = (prop('ActiveState'), prop('MainPID'), prop('WorkingDirectory'))
    target = NEW / 'node_modules/.vite-temp'
    assert target.is_dir() and not target.is_symlink()
    with tempfile.TemporaryDirectory(prefix='workspace-sandbox-', dir='/var/cache/mimirelation') as temp:
        child = ('from pathlib import Path\nimport errno\n'
                 'p=Path(' + repr(str(NEW / 'package.json')) + ')\n'
                 'try:\n f=p.open("ab");f.close();raise AssertionError("source writable")\n'
                 'except OSError as e: assert e.errno==errno.EROFS\n'
                 'p=Path(' + repr(str(target / 'probe.txt')) + ')\n'
                 'p.write_text("isolated cache");p.unlink()\n'
                 'assert not Path(' + repr(str(NEW / '.git/HEAD')) + ').exists()\n')
        run(['systemd-run', '--quiet', '--wait', '--pipe', '--collect',
             '--property=ReadOnlyPaths=' + str(NEW),
             '--property=InaccessiblePaths=' + str(NEW / '.git'),
             '--property=BindPaths=' + temp + ':' + str(target),
             '--property=ReadWritePaths=' + str(target), '/usr/bin/python3', '-c', child])
    assert before == (prop('ActiveState'), prop('MainPID'), prop('WorkingDirectory'))
    print('SANDBOX_PROBE_OK: read-only source, isolated writable cache, hidden .git; canonical service preserved')


def check():
    assert prop('WorkingDirectory') == str(NEW) and prop('ActiveState') == 'active'
    assert prop('User') == prop('Group') == 'mimirelation'
    assert sha(DROPIN) == sha(HERE / DROPIN.name)
    for name, expected in PLAN['preservedDropins'].items():
        assert sha(DROPIN.parent / name) == expected
    for private in ['profile', 'sessions']:
        result = subprocess.run(['runuser', '-u', 'mimirelation', '--', 'test', '-r', '/srv/jasmine-pi-dev/' + private])
        assert result.returncode != 0, 'Private Pi directory exposed'
    # Cache mount sources belong to the service; source remains root-owned.
    assert NEW.stat().st_uid == 0
    health()
    run(['/opt/infra/mimirelation/node/bin/node', str(NEW / 'scripts/check-vite-module-graph.mjs'),
         '--base=http://127.0.0.1:5173', '--host=host.tailnet.example', '--minimum=20', '--concurrency=4'])
    print(json.dumps({'canonical': 'remote-git', 'active': True, 'workingDirectory': prop('WorkingDirectory')}))


def apply():
    preflight()
    owner = pwd.getpwnam('mimirelation')
    parent = NEW.parent
    old_stat = parent.stat()
    doc = {'issue': 856, 'planSha256': sha(HERE / 'plan.json'), 'previousWorkingDirectory': str(OLD),
           'gitHead': PLAN['gitHead'], 'parentMode': old_stat.st_mode & 0o777,
           'parentGid': old_stat.st_gid, 'applicationStopIssued': False}
    save(doc, 'preparing')
    (STATE / 'prepare-backup-source.before').write_bytes(BACKUP_SCRIPT.read_bytes())
    (STATE / 'prepare-backup-source.before').chmod(0o600)
    # Traverse only; profile/sessions remain root-private and are also hidden in the unit.
    os.chown(parent, 0, owner.pw_gid)
    parent.chmod(0o710)
    for name in ['.vite', '.vite-temp']:
        (NEW / 'node_modules' / name).mkdir(exist_ok=True)
        cache = Path('/var/cache/mimirelation/remote-git') / name.lstrip('.')
        cache.mkdir(mode=0o750, parents=True, exist_ok=True)
        os.chown(cache, owner.pw_uid, owner.pw_gid)
    assert subprocess.run(['runuser', '-u', 'mimirelation', '--', 'test', '-r', str(NEW / 'package.json')]).returncode == 0
    doc['applicationStopIssued'] = True
    save(doc, 'stopping')
    run(['systemctl', 'stop', UNIT])
    save(doc, 'stopped')
    DROPIN.write_bytes((HERE / DROPIN.name).read_bytes())
    DROPIN.chmod(0o644)
    BACKUP_SCRIPT.write_bytes((HERE / 'prepare-backup-source.sh').read_bytes())
    BACKUP_SCRIPT.chmod(0o755)
    save(doc, 'installed')
    run(['systemctl', 'daemon-reload'])
    run(['systemctl', 'start', UNIT])
    save(doc, 'started')
    deadline = time.monotonic() + 50
    while True:
        try:
            health()
            break
        except Exception:
            if time.monotonic() >= deadline:
                raise
            time.sleep(1)
    check()
    save(doc, 'awaiting-browser-and-controller-retirement')


def rollback():
    doc = document()
    assert doc and doc['planSha256'] == sha(HERE / 'plan.json')
    assert doc['phase'] != 'rolled-back'
    if DROPIN.exists():
        assert sha(DROPIN) == sha(HERE / DROPIN.name)
    else:
        assert doc['phase'] in ['preparing', 'stopping', 'stopped'], 'Unexpected missing override'
    previous_script = STATE / 'prepare-backup-source.before'
    if previous_script.exists():
        assert sha(previous_script) == PLAN['previousBackupScriptSha256']
    else:
        assert sha(BACKUP_SCRIPT) == PLAN['previousBackupScriptSha256']
    save(doc, 'rolling-back')
    run(['systemctl', 'stop', UNIT])
    DROPIN.unlink(missing_ok=True)
    if previous_script.exists():
        BACKUP_SCRIPT.write_bytes(previous_script.read_bytes())
        BACKUP_SCRIPT.chmod(0o755)
    os.chown(NEW.parent, 0, doc['parentGid'])
    NEW.parent.chmod(doc['parentMode'])
    run(['systemctl', 'daemon-reload'])
    run(['systemctl', 'start', UNIT])
    assert prop('WorkingDirectory') == str(OLD)
    save(doc, 'rolled-back')
    print('Runtime restored to the preserved mirror; DB and Mutagen were not restored/resumed.')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('phase', choices=['preflight', 'probe', 'apply', 'check', 'status', 'rollback', 'finish'])
    phase = parser.parse_args().phase
    if phase == 'status':
        print(json.dumps({'journal': document(), 'active': prop('ActiveState'), 'workingDirectory': prop('WorkingDirectory')}))
    elif phase == 'finish':
        check()
        doc = document()
        assert doc['phase'] == 'awaiting-browser-and-controller-retirement'
        proof = json.loads((STATE / 'browser-and-controller-proof.json').read_text())
        assert proof['origin'] == 'https://host.tailnet.example' and proof['identityStatus'] == 200
        assert proof['controllerRetired'] is True and proof['browserVerified'] is True
        save(doc, 'complete')
    else:
        globals()[phase]()
