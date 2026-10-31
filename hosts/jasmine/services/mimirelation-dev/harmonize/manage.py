#!/usr/bin/env python3
"""infra#858 fixed-host, exact-source path harmonization. Default is offline dry-run."""
import argparse
import hashlib
import json
from pathlib import Path
import shlex
import subprocess

HERE = Path(__file__).resolve().parent
PROFILE = HERE.parent
INFRA = HERE.parents[4]
HOST = 'root@host.tailnet.example'
ROOT = '/srv/mimirelation-dev'
TOOLS = '/opt/infra/mimirelation-dev'


def payload():
    files = {}
    def add(destination, source, mode=0o600):
        files[destination] = {'content': source.read_text(), 'mode': mode}
    active = ['pilot.json', 'launch.sh', 'context.md', 'starship.toml', 'shell.bash', 'tuios-link.sh', 'preview.py']
    for name in active:
        add(ROOT + '/' + name, PROFILE / name, 0o700 if name.endswith(('.sh', '.py')) else 0o600)
    declaration = [*active, 'settings.json', 'models.json', 'skills.json', 'dev-shell.json',
                   'package.json', 'package-lock.json', 'install.py']
    for name in declaration:
        add(TOOLS + '/declaration/' + name, PROFILE / name)
    add(TOOLS + '/workspace-backup/config.json', HERE / 'config.json')
    add(TOOLS + '/workspace-backup/workspace-backup.py', PROFILE / 'backup/workspace-backup.py')
    for suffix in ['service', 'timer']:
        add('/etc/systemd/system/mimirelation-workspace-backup.' + suffix,
            HERE / ('mimirelation-workspace-backup.' + suffix), 0o644)
    add('/etc/systemd/system/mimirelation.service.d/90-remote-git-workspace.conf',
        HERE / '90-remote-git-workspace.conf', 0o644)
    add('/usr/local/libexec/mimirelation-prepare-backup-source',
        PROFILE.parent / 'mimirelation/backup/prepare-backup-source.sh', 0o755)
    result = {'files': files, 'hashes': {k: hashlib.sha256(v['content'].encode()).hexdigest() for k, v in files.items()}}
    # Include the runner itself and file modes in the source agreement.
    graph = {'files': files, 'runner': (HERE / 'migrate.py').read_text()}
    result['sha256'] = hashlib.sha256(json.dumps(graph, sort_keys=True).encode()).hexdigest()
    return result


def remote(*args, data=None):
    subprocess.run(['tailscale', 'ssh', HOST, shlex.join(args)], input=data, text=True, check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('phase', nargs='?', default='dry-run', choices=[
        'dry-run', 'preflight', 'apply', 'recover-rename', 'check', 'status', 'backup-verify', 'backup-enable', 'finish', 'rollback'])
    parser.add_argument('--expected-source-sha256')
    parser.add_argument('--browser-proof', type=Path)
    args = parser.parse_args()
    content = payload()
    if args.phase == 'dry-run':
        print(json.dumps({'host': HOST, 'sha256': content['sha256'], 'files': content['hashes'],
                          'moves': {'/srv/jasmine-pi-dev': ROOT, '/opt/infra/jasmine-pi-dev': TOOLS},
                          'preserveExistingPanesWithAliases': True}, indent=2))
        return
    if args.phase in ['apply', 'recover-rename', 'finish', 'rollback']:
        assert args.expected_source_sha256 == content['sha256'], 'Exact reviewed source required'
    if args.phase == 'backup-verify':
        remote('python3', TOOLS + '/workspace-backup/workspace-backup.py', '--verify-restore')
    elif args.phase == 'backup-enable':
        remote('python3', '-c',
               'import json,subprocess;from pathlib import Path;'
               'p=json.loads(Path("/var/lib/mimirelation-workspace-backup/restore-proof.json").read_text());'
               'assert all(p[k] is True for k in ["restoreVerified","uncommittedProofVerified","exclusionsVerified"]);'
               'subprocess.run(["systemctl","enable","--now","mimirelation-workspace-backup.timer"],check=True)')
    else:
        proof = json.loads(args.browser_proof.read_text()) if args.browser_proof else None
        program = (HERE / 'migrate.py').read_text() + '\nexecute(' + repr(content) + ', ' + repr(args.phase) + ', ' + repr(proof) + ')\n'
        remote('python3', '-', data=program)


if __name__ == '__main__':
    main()
