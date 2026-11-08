#!/usr/bin/env python3
"""Load a Google OAuth client from stdin into the pro keyring."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

root = Path.home() / 'c/gogcli'
profile = root / 'runtime/pro'
if os.uname().nodename != 'browallia' or os.geteuid() == 0:
    raise SystemExit('wrong target')
client = json.load(sys.stdin)
if not any(isinstance(v, dict) and v.get('client_id') and v.get('client_secret') for v in client.values()):
    raise SystemExit('invalid OAuth client')
fd, name = tempfile.mkstemp(prefix='gog-client-', dir=profile)
try:
    os.fchmod(fd, 0o600)
    with os.fdopen(fd, 'w') as stream:
        json.dump(client, stream)
    result = subprocess.run([str(root / 'ops/scripts/gog-profile'), 'pro', 'auth', 'credentials', 'set', name], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if result.returncode:
        raise SystemExit('OAuth client import failed; inspect state before retry')
finally:
    os.unlink(name)
print('professional OAuth client imported')
