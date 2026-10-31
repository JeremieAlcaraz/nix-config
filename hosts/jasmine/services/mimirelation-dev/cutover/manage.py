#!/usr/bin/env python3
"""infra#856: explicit fixed-host phases for backup, cutover and retirement."""
import argparse
import hashlib
import io
import json
import os
from pathlib import Path
import shlex
import subprocess
import tarfile

HERE = Path(__file__).resolve().parent
INFRA = HERE.parents[4]
PROFILE = HERE.parent
REMOTE = '/opt/infra/jasmine-pi-dev/cutover'
BACKUP = '/opt/infra/jasmine-pi-dev/workspace-backup'
HOST = 'root@host.tailnet.example'


def run(args, **kw):
    return subprocess.run(args, check=True, **kw)


def remote(*args, data=None, capture=False):
    return run(['tailscale', 'ssh', HOST, shlex.join(args)], input=data,
               stdout=subprocess.PIPE if capture else None, stderr=subprocess.STDOUT if capture else None)


def python(code, capture=False):
    return remote('python3', '-', data=code.encode(), capture=capture)


def upload(directory, destination, names):
    archive = io.BytesIO()
    with tarfile.open(fileobj=archive, mode='w') as tar:
        for name in names:
            entry = tar.gettarinfo(str(directory / name), arcname=name)
            entry.mode = 0o600
            with (directory / name).open('rb') as stream:
                tar.addfile(entry, stream)
    code = ('import fcntl,io,os,sys,tarfile\nfrom pathlib import Path\n'
            'os.umask(0o077)\ndest=Path(' + repr(destination) + ')\n'
            'dest.mkdir(mode=0o700,parents=True,exist_ok=True)\n'
            'names=' + repr(names) + '\n'
            'raw=sys.stdin.buffer.read()\n'
            'lock=open("/run/jasmine-workspace-backup.lock","a")\n'
            'fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)\n'
            'with tarfile.open(fileobj=io.BytesIO(raw),mode="r:") as archive:\n'
            ' assert sorted(m.name for m in archive.getmembers())==sorted(names)\n'
            ' content={name:archive.extractfile(name).read() for name in names}\n'
            ' if dest.name=="cutover" and Path("/var/lib/jasmine-workspace-cutover/receipt.json").exists():\n'
            '  assert all((dest/name).read_bytes()==data for name,data in content.items()),"Cutover journal exists: staging drift refused"\n'
            ' else:\n'
            '  for name,data in content.items():\n'
            '   assert Path(name).name==name\n'
            '   target=dest/name\n   temp=target.with_suffix(target.suffix+".new")\n'
            '   temp.write_bytes(data)\n   temp.chmod(0o600)\n   temp.replace(target)\n')
    remote('python3', '-c', code, data=archive.getvalue())


def plan():
    data = json.loads((HERE / 'plan.json').read_text())
    assert data['host'] == 'jasmine' and data['ctid'] == 157
    for name, expected in data['files'].items():
        assert hashlib.sha256((HERE / name).read_bytes()).hexdigest() == expected, 'Reviewed file drift: ' + name
    for name, expected in data['backupFiles'].items():
        assert hashlib.sha256((PROFILE / 'backup' / name).read_bytes()).hexdigest() == expected, 'Backup source drift: ' + name
    return data, hashlib.sha256((HERE / 'plan.json').read_bytes()).hexdigest()


def retire(proof_path):
    proof = json.loads(proof_path.read_text())
    assert proof['origin'] == 'https://host.tailnet.example'
    assert proof['identityStatus'] == 200 and proof['browserVerified'] is True
    remote('python3', REMOTE + '/cutover.py', 'check')
    status = json.loads(remote('python3', REMOTE + '/cutover.py', 'status', capture=True).stdout)
    assert status['journal']['phase'] == 'awaiting-browser-and-controller-retirement'
    label = 'com.jeremiealcaraz.live-mirror.mimirelation-sync'
    domain = 'gui/' + str(os.getuid())
    target = domain + '/' + label
    run(['launchctl', 'disable', target])
    loaded = subprocess.run(['launchctl', 'print', target], capture_output=True)
    if loaded.returncode == 0:
        run(['launchctl', 'bootout', target])
    assert subprocess.run(['launchctl', 'print', target], capture_output=True).returncode != 0
    disabled = run(['launchctl', 'print-disabled', domain], capture_output=True, text=True).stdout
    assert '"' + label + '" => disabled' in disabled or '"' + label + '" => true' in disabled
    controller = INFRA / 'ops/mutagen/live-mirror/live-mirror.sh'
    profile = INFRA / 'hosts/marigold/services/mimirelation-sync/live-mirror.json'
    run([str(controller), str(profile), 'pause'])
    status = run([str(controller), str(profile), 'status'], capture_output=True, text=True).stdout
    assert 'Paused' in status, 'Mutagen pause not verified'
    retired = {'state': 'retired', 'profile': 'mimirelation-sync', 'issue': 856,
               'authority': 'jasmine:/srv/jasmine-pi-dev/repo',
               'reason': 'Canonical remote Git workspace; old mirror preserved for rollback.'}
    (profile.parent / 'retired.json').write_text(json.dumps(retired, indent=2) + '\n')
    proof['controllerRetired'] = True
    python('from pathlib import Path\nimport json\np=Path("/var/lib/jasmine-workspace-cutover/browser-and-controller-proof.json")\np.write_text(' + repr(json.dumps(proof, indent=2) + '\n') + ')\np.chmod(0o600)\n')
    remote('python3', REMOTE + '/cutover.py', 'finish')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('phase', nargs='?', default='dry-run', choices=[
        'dry-run', 'backup-install', 'backup-verify', 'backup-enable', 'stage',
        'preflight', 'probe', 'apply', 'check', 'status', 'rollback', 'retire-controller'])
    parser.add_argument('--expected-plan-sha256')
    parser.add_argument('--browser-proof', type=Path)
    options = parser.parse_args()
    data, digest = plan()
    if options.phase == 'dry-run':
        print(json.dumps({'plan': data, 'sha256': digest}, indent=2))
        return
    if options.phase in ['apply', 'rollback', 'retire-controller']:
        assert options.expected_plan_sha256 == digest, 'Exact reviewed plan hash required'
    if options.phase == 'backup-install':
        names = ['workspace-backup.py', 'config.json', 'jasmine-workspace-backup.service', 'jasmine-workspace-backup.timer']
        upload(PROFILE / 'backup', BACKUP, names)
        python('from pathlib import Path\nimport shutil,subprocess\n'
               'p=Path(' + repr(BACKUP) + ')\n'
               'for name in ["jasmine-workspace-backup.service","jasmine-workspace-backup.timer"]:\n'
               ' target=Path("/etc/systemd/system")/name\n shutil.copyfile(p/name,target)\n target.chmod(0o644)\n'
               'subprocess.run(["systemctl","daemon-reload"],check=True)\n')
    elif options.phase == 'backup-verify':
        remote('python3', BACKUP + '/workspace-backup.py', '--verify-restore')
    elif options.phase == 'backup-enable':
        python('from pathlib import Path\nimport json,subprocess\n'
               'p=json.loads(Path("/var/lib/jasmine-workspace-backup/restore-proof.json").read_text())\n'
               'assert p["restoreVerified"] and p["uncommittedProofVerified"] and p["exclusionsVerified"]\n'
               'subprocess.run(["systemctl","enable","--now","jasmine-workspace-backup.timer"],check=True)\n')
    elif options.phase == 'stage':
        upload(HERE, REMOTE, ['plan.json', *data['files']])
    elif options.phase == 'retire-controller':
        assert options.browser_proof
        retire(options.browser_proof)
    else:
        code = ('from pathlib import Path\nimport hashlib,json,subprocess\n'
                'p=Path(' + repr(REMOTE) + ')\n'
                'assert hashlib.sha256((p/"plan.json").read_bytes()).hexdigest()==' + repr(digest) + '\n'
                'c=json.loads((p/"plan.json").read_text())\n'
                'for name,want in c["files"].items(): assert hashlib.sha256((p/name).read_bytes()).hexdigest()==want\n'
                'subprocess.run(["python3",str(p/"cutover.py"),' + repr(options.phase) + '],check=True)\n')
        python(code)


if __name__ == '__main__':
    main()
