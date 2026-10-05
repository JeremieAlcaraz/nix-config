#!/usr/bin/env python3
"""Targeted Notion env convergence. Token comes via stdin, never argv/output."""
import argparse
import fcntl
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

KEYS = ('NOTION_API_KEY', 'NOTION_API_TOKEN')
PATTERN = re.compile(r'^\s*(?:export\s+)?(?:NOTION_API_KEY|NOTION_API_TOKEN)\s*=')


def validate(token):
    if not isinstance(token, str) or not re.fullmatch(r'(?:ntn_|secret_)[A-Za-z0-9_-]{16,}', token):
        raise ValueError('invalid Notion token shape; value suppressed')
    return token


def render(original, token):
    validate(token)
    # Fail closed on multiline/escaped quotes: never misclassify a foreign value's
    # continuation as a managed assignment. Preserve ordinary inline comments.
    for line in original.splitlines():
        if re.match(r'^\s*(?:export\s+)?[A-Za-z_][A-Za-z0-9_]*\s*=', line):
            value = line.split('=', 1)[1].strip()
            if value.startswith(('"', "'")):
                if '\\' in value or value.count(value[0]) != 2:
                    raise ValueError('ambiguous quoted dotenv value refused')
    retained = ''.join(line for line in original.splitlines(keepends=True) if not PATTERN.match(line))
    if retained and not retained.endswith('\n'):
        retained += '\n'
    return retained + ''.join(f'{key}={token}\n' for key in KEYS)


def atomic(path, data):
    fd, name = tempfile.mkstemp(prefix='.notion-', dir=path.parent)
    try:
        os.fchmod(fd, 0o600)
        with os.fdopen(fd, 'w') as stream:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(name, path)
        directory = os.open(path.parent, os.O_DIRECTORY)
        try:
            os.fsync(directory)
        finally:
            os.close(directory)
    finally:
        if os.path.exists(name):
            os.unlink(name)


def apply(home, token, lock):
    validate(token)
    env = home / '.env'
    if env.is_symlink() or not env.is_file():
        raise ValueError('runtime .env must be an existing regular file')
    with open(lock, 'a') as stream:
        os.chmod(lock, 0o600)
        fcntl.flock(stream, fcntl.LOCK_EX)
        original = env.read_text()
        candidate = render(original, token)
        # Fail-closed marker protects the live env against general runtime sync.
        atomic(home / '.notion-managed', 'Managed by infra #844; targeted convergence only.\n')
        if candidate != original:
            atomic(home / '.env.notion-previous', original)
            atomic(env, candidate)
        os.chmod(env, 0o600)
    return {'changed': candidate != original, 'restart_performed': False}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('mode', choices=('apply', 'check'))
    parser.add_argument('--home', type=Path, default=Path('/root/.local/state/hermes-runtime'))
    parser.add_argument('--lock', type=Path, default=Path('/run/lock/hermes-runtime-sync.lock'))
    args = parser.parse_args()
    try:
        if args.mode == 'apply':
            import sys
            result = apply(args.home, json.load(sys.stdin)['token'], args.lock)
        else:
            from dotenv import dotenv_values
            values = dotenv_values(args.home / '.env')
            pid = int(subprocess.check_output(['systemctl', 'show', 'hermes-gateway.service', '-p', 'MainPID', '--value']))
            entries = Path(f'/proc/{pid}/environ').read_bytes().split(b'\0')
            env = dict(item.split(b'=', 1) for item in entries if b'=' in item)
            result = {'managed': (args.home / '.notion-managed').is_file(), 'pid': pid,
                      'file_keys_present': {key: bool(values.get(key)) for key in KEYS},
                      'process_keys_present': {key: bool(env.get(key.encode())) for key in KEYS},
                      'file_aliases_equal': bool(values.get(KEYS[0])) and values.get(KEYS[0]) == values.get(KEYS[1]),
                      'file_process_match': all(bool(values.get(key)) and env.get(key.encode()) == values[key].encode() for key in KEYS)}
        print(json.dumps(result))
    except Exception:
        # Do not print exception text: a parser or subprocess can include a secret.
        print('Notion operation refused; secret/error details suppressed', file=__import__('sys').stderr)
        return 1
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
