#!/usr/bin/env python3
"""Import one validated pro recovery bundle from stdin into a new Linux profile."""
import json
import os
from pathlib import Path
import subprocess
import tempfile

root = Path.home() / 'c/gogcli'
profile = root / 'runtime/pro'
if os.uname().nodename != 'browallia' or os.geteuid() == 0:
    raise SystemExit('wrong target')
bundle = json.load(__import__('sys').stdin)
token = bundle.get('token', {})
if token.get('email') != 'you@example.com' or token.get('client') != 'default' or not token.get('refresh_token') or not bundle.get('oauth_client'):
    raise SystemExit('invalid recovery identity')
password = profile / 'keyring-password'
if not password.is_file() or password.is_symlink() or password.stat().st_mode & 0o777 != 0o600:
    raise SystemExit('invalid password file')
data = profile / 'data'
data.mkdir(mode=0o700, exist_ok=True)
credentials = data / 'credentials.json'
fd = os.open(credentials, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
with os.fdopen(fd, 'w') as stream:
    json.dump(bundle['oauth_client'], stream)
fd, token_path = tempfile.mkstemp(prefix='gog-import-', dir=profile)
try:
    os.fchmod(fd, 0o600)
    with os.fdopen(fd, 'w') as stream:
        json.dump(token, stream)
    result = subprocess.run([str(root / 'ops/scripts/gog-profile'), 'pro', 'auth', 'tokens', 'import', token_path], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)
    if result.returncode:
        raise SystemExit('token import failed; inspect state before retry')
finally:
    os.unlink(token_path)
print('professional token imported')
