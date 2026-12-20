#!/usr/bin/env python3
"""Install the scoped MimiRelation Mac entry point; no shell rc replacement."""
import argparse
import json
from pathlib import Path
import shutil
import subprocess

HERE = Path(__file__).resolve().parent
MANAGER = HERE.parent / 'manage.py'
TARGET = Path.home() / '.local/bin/mimirelation'
MARKER = '# Managed by infra#858: MimiRelation remote development'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('phase', choices=['install', 'check'])
    args = parser.parse_args()
    python = shutil.which('python3')
    assert python and ' ' not in python and ' ' not in str(MANAGER)
    body = ('#!/bin/sh\n' + MARKER + '\n'
            'if [ "$#" -eq 0 ]; then set -- attach; fi\n'
            'exec ' + python + ' ' + str(MANAGER) + ' "$@"\n')
    if args.phase == 'install':
        if TARGET.exists():
            assert TARGET.is_file() and not TARGET.is_symlink() and MARKER in TARGET.read_text(), 'Existing command needs inspection'
        TARGET.parent.mkdir(parents=True, exist_ok=True)
        TARGET.write_text(body)
        TARGET.chmod(0o755)
        old = Path.home() / '.local/state/infra/jasmine-pi-dev'
        new = old.with_name('mimirelation-dev')
        if old.exists() and not old.is_symlink():
            assert not new.exists(), 'Two local tunnel states require inspection'
            old.rename(new)
            old.symlink_to(new, target_is_directory=True)
        subprocess.run([python, str(MANAGER), 'connect'], check=True)
    assert TARGET.read_text() == body
    subprocess.run([str(TARGET), 'dry-run'], check=True, capture_output=True)
    result = subprocess.run(['/usr/bin/env', 'fish', '-c', 'command -s mimirelation'], capture_output=True, text=True, check=True)
    assert result.stdout.strip() == str(TARGET), 'Command missing from Fish PATH'
    print(json.dumps({'command': str(TARGET), 'default': 'attach', 'fishPathVerified': True}))


if __name__ == '__main__':
    main()
