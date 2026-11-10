#!/usr/bin/env python3
"""One-time owner authentication through a local TTY, never chat/argv/files."""
import argparse
import getpass
import json
import os
from pathlib import Path
import subprocess
import sys

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--config', required=True)
parser.add_argument('--journal', required=True)
a = parser.parse_args()
if not os.environ.get('TMUX') or not sys.stdin.isatty():
    parser.error('Run in the existing dedicated 1Password tmux session with a local terminal.')
if not Path(a.config).is_absolute() or not Path(a.journal).is_absolute():
    parser.error('Absolute configuration and fresh journal paths required.')
if not Path(a.config).is_file() or Path(a.journal).exists():
    parser.error('Existing configuration and a new, unused journal required.')
try:
    config = json.loads(Path(a.config).read_text())
except (OSError, ValueError):
    parser.error('Configuration cannot be read.')
if config.get('version') != 2 or config.get('workspace', {}).get('vault') in (None, '', 'REPLACE'):
    parser.error('Shared workspace configuration with an explicit vault required.')
password = getpass.getpass('Gitea password for jeremiealcaraz (not stored): ')
otp = getpass.getpass('Current Gitea 2FA code, if enabled (otherwise Enter): ')
controller = Path(__file__).with_name('gitea-access-op.mjs')
result = subprocess.run(['node', str(controller), '--bootstrap', '--config', a.config, '--journal', a.journal],
                        input=json.dumps({'username': 'jeremiealcaraz', 'password': password, 'otp': otp}), text=True)
sys.exit(result.returncode)
