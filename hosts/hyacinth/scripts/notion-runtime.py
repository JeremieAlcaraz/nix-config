#!/usr/bin/env python3
"""Read-only Notion credential check on Hyacinth (#844).

The value itself is converged from 1Password by hermes-env-secrets.py (#902).
Outputs booleans and the gateway PID only, never a value or hash.
"""
import argparse
import json
from pathlib import Path
import subprocess

KEYS = ('NOTION_API_KEY', 'NOTION_API_TOKEN')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('mode', choices=('check',))
    parser.add_argument('--home', type=Path, default=Path('/root/.local/state/hermes-runtime'))
    args = parser.parse_args()
    try:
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
