#!/usr/bin/env python3
"""Checkout layout rename repo -> mimirelation on Jasmine. Default is offline dry-run."""
import argparse
import hashlib
import json
from pathlib import Path
import shlex
import subprocess

HERE = Path(__file__).resolve().parent
PROFILE = HERE.parent
HOST = 'root@host.tailnet.example'
ROOT = '/srv/mimirelation-dev'
TOOLS = '/opt/infra/mimirelation-dev'


def payload():
    files = {}
    def add(destination, source, mode=0o600):
        files[destination] = {'content': source.read_text(), 'mode': mode}
    for name in ['launch.sh', 'shell.bash', 'context.md']:
        add(ROOT + '/' + name, PROFILE / name, 0o700 if name.endswith(('.sh', '.py')) else 0o600)
    for name in ['launch.sh', 'shell.bash', 'context.md', 'dev-shell.json']:
        add(TOOLS + '/declaration/' + name, PROFILE / name)
    add(TOOLS + '/workspace-backup/config.json', PROFILE / 'harmonize/config.json')
    add('/etc/systemd/system/mimirelation.service.d/90-remote-git-workspace.conf',
        PROFILE / 'harmonize/90-remote-git-workspace.conf', 0o644)
    add('/usr/local/libexec/mimirelation-prepare-backup-source',
        PROFILE.parent / 'mimirelation/backup/prepare-backup-source.sh', 0o755)
    graph = {'files': files, 'runner': (HERE / 'rename.py').read_text()}
    return {'files': files, 'sha256': hashlib.sha256(json.dumps(graph, sort_keys=True).encode()).hexdigest()}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('phase', nargs='?', default='dry-run',
                        choices=['dry-run', 'preflight', 'apply', 'status', 'finish', 'rollback'])
    parser.add_argument('--expected-source-sha256')
    args = parser.parse_args()
    content = payload()
    if args.phase == 'dry-run':
        print(json.dumps({'host': HOST, 'sha256': content['sha256'], 'move': {ROOT + '/repo': ROOT + '/mimirelation'},
                          'compatLink': ROOT + '/repo -> mimirelation (removed by finish)',
                          'files': {k: hashlib.sha256(v['content'].encode()).hexdigest()
                                    for k, v in content['files'].items()}}, indent=2))
        return
    if args.phase in ['apply', 'finish', 'rollback']:
        assert args.expected_source_sha256 == content['sha256'], 'Exact reviewed source required'
    program = (HERE / 'rename.py').read_text() + '\nexecute(' + repr(content) + ', ' + repr(args.phase) + ')\n'
    subprocess.run(['tailscale', 'ssh', HOST, shlex.join(['python3', '-'])], input=program, text=True, check=True)


if __name__ == '__main__':
    main()
