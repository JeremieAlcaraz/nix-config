#!/usr/bin/env python3
"""Frontend-only preview; canonical Tailscale identity is required for secure data."""
import os
from pathlib import Path
import re
import urllib.request

root = Path('/srv/mimirelation-dev')
os.chdir(root / 'repo')
with urllib.request.urlopen('http://127.0.0.1:5173/src/data/secureRequest.ts', timeout=15) as response:
    source = response.read(2_000_000).decode()
flags = {}
for name in ('SECURITY', 'ACTIONS', 'CHAT', 'CAPTURE', 'NOTES', 'QUERY'):
    key = 'VITE_MIMIRELATION_' + name
    match = re.search(r'"' + key + r'"\s*:\s*"([01])"', source)
    if not match:
        raise SystemExit('Missing public frontend flag: ' + key)
    flags[key] = match[1]
env = dict(os.environ, **flags, VITE_POCKETBASE_SAME_ORIGIN='1',
           MIMIRELATION_POCKETBASE_URL='http://127.0.0.1:8170',
           MIMIREMIND_RELAY_URL='http://127.0.0.1:8181', MIMIRELATION_LIVE='0')
env['PATH'] = '/opt/infra/mimirelation/node/bin:/usr/local/bin:/usr/bin:/bin'
print('Frontend-only preview: http://127.0.0.1:5174 (secure data requires canonical Tailscale origin)', flush=True)
os.execvpe('npm', ['npm', 'run', 'dev:web', '--', '--port', '5174', '--strictPort'], env)
