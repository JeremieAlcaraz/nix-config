#!/usr/bin/env python3
"""Converge Marigold A2A .env entries; the token arrives on stdin, never argv or stdout."""
import json
import os
from pathlib import Path
import sys
import tempfile
import time

HERE = Path(__file__).resolve().parent
ENV = Path.home() / '.hermes/.env'


def main():
    apply = sys.argv[1:] == ['apply']
    if sys.argv[1:] not in ([], ['apply']):
        sys.exit('usage: env-secret.py [apply] < token')
    token = sys.stdin.read().strip()
    if len(token) < 32 or any(c.isspace() or c in ',:' for c in token):
        sys.exit('Refusing: token missing or malformed; nothing written.')
    desired = dict(json.loads((HERE / 'settings.json').read_text())['marigold_env'])
    desired['A2A_PEER_TOKENS'] = f'hyacinth:{token}'
    lines = ENV.read_text().splitlines()
    seen, out, status = set(), [], {}
    for line in lines:
        key = line.split('=', 1)[0].strip() if '=' in line and not line.lstrip().startswith('#') else None
        if key in desired:
            if key in seen:
                status[key] = 'duplicate removed'
                continue
            seen.add(key)
            value = line.split('=', 1)[1].strip().strip('"\'')
            same = value == desired[key]
            status[key] = 'unchanged' if same else 'changed'
            out.append(line if same else f'{key}={desired[key]}')
        else:
            out.append(line)
    for key, value in desired.items():
        if key not in seen:
            status[key] = 'added'
            out.append(f'{key}={value}')
    for key in sorted(status):
        print(f'  {key:20} {status[key]}')
    if all(s == 'unchanged' for s in status.values()):
        print('NO CHANGE')
    elif not apply:
        print('DRY RUN: restart needed after apply')
    else:
        stamp = time.strftime('%Y%m%dT%H%M%SZ', time.gmtime())
        backup = ENV.with_name(f'.env.before-a2a-906-{stamp}')
        fd = os.open(backup, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, 'w') as handle:
            handle.write(ENV.read_text())
        fd, tmp = tempfile.mkstemp(dir=ENV.parent, prefix='.env.')
        with os.fdopen(fd, 'w') as handle:
            handle.write('\n'.join(out) + '\n')
        os.chmod(tmp, 0o600)
        os.replace(tmp, ENV)
        print(f'APPLIED; backup {backup}; restart needed')


if __name__ == '__main__':
    main()
