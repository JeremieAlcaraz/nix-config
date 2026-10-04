#!/usr/bin/env python3
"""Start/stop/restart only a credential-free, loopback API gateway fixture."""
import argparse
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import time
import urllib.request

RUNNER = '''
import socket, sys, runpy
original = socket.socket.connect
def loopback_only(sock, address):
    if isinstance(address, tuple) and address[0] not in ('127.0.0.1', '::1', 'localhost'):
        raise RuntimeError('external TCP disabled in gateway fixture')
    return original(sock, address)
socket.socket.connect = loopback_only
socket.socket.connect_ex = lambda sock, address: (loopback_only(sock, address) or 0)
sys.argv = ['hermes', 'gateway', 'run']
runpy.run_module('hermes_cli.main', run_name='__main__')
'''


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, required=True)
    parser.add_argument('--python', type=Path, required=True)
    parser.add_argument('--home', type=Path, required=True)
    args = parser.parse_args()
    home = args.home.resolve()
    if not str(home).startswith('/var/tmp/hermes-upgrade-rehearsal.'):
        parser.error('home must be inside the private rehearsal root')
    home.mkdir(mode=0o700)
    user = home / 'user'
    user.mkdir(mode=0o700)
    with socket.socket() as listener:
        listener.bind(('127.0.0.1', 0))
        port = listener.getsockname()[1]
    key = 'fixture-only-key-not-a-production-credential-842'
    config = {'model': {'provider': 'custom', 'default': 'fixture-model',
                        'base_url': 'http://127.0.0.1:9/v1'},
              'approvals': {'mode': 'manual', 'cron_mode': 'deny'},
              'kanban': {'dispatch_in_gateway': False},
              'curator': {'enabled': False}}
    (home / 'config.yaml').write_text(json.dumps(config))
    (home / 'config.yaml').chmod(0o600)
    unit = f'hermes-upgrade-842-fixture-{os.getpid()}'
    assert unit.startswith('hermes-upgrade-842-fixture-')
    production_before = subprocess.check_output(['systemctl', 'show', 'hermes-gateway.service', '-p', 'MainPID'])
    events = []
    try:
        for cycle in (1, 2):
            subprocess.run(['systemd-run', '--quiet', '--collect', '--unit', unit,
                            '-p', 'MemoryMax=256M', '-p', 'CPUQuota=50%', '-p', 'RuntimeMaxSec=90',
                            '-p', 'TimeoutStopSec=15', '--working-directory', str(args.source),
                            'env', '-i', f'HOME={user}', f'HERMES_HOME={home}',
                            f'PATH={args.python.parent}:/usr/bin:/bin',
                            'API_SERVER_ENABLED=true', 'API_SERVER_HOST=127.0.0.1',
                            f'API_SERVER_PORT={port}', f'API_SERVER_KEY={key}',
                            'OPENAI_API_KEY=fixture-not-a-real-key',
                            'OPENAI_BASE_URL=http://127.0.0.1:9/v1',
                            str(args.python), '-c', RUNNER], check=True, timeout=10)
            deadline = time.monotonic() + 35
            while True:
                try:
                    request = urllib.request.Request(f'http://127.0.0.1:{port}/health',
                                                     headers={'Authorization': f'Bearer {key}'})
                    with urllib.request.urlopen(request, timeout=1) as response:
                        assert response.status == 200
                    break
                except Exception:
                    if time.monotonic() > deadline:
                        raise RuntimeError('fixture health not ready; see its private journal')
                    time.sleep(0.5)
            subprocess.run(['systemctl', 'stop', unit], check=True, timeout=20)
            events.append({'cycle': cycle, 'health': 200, 'stopped': True})
        assert subprocess.check_output(['systemctl', 'show', 'hermes-gateway.service', '-p', 'MainPID']) == production_before
        print(json.dumps({'fixture_gateway_lifecycle': 'ok', 'cycles': events,
                          'production_pid_unchanged': True, 'real_credentials_loaded': False}))
    finally:
        subprocess.run(['systemctl', 'stop', unit], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=20)
        subprocess.run(['systemctl', 'reset-failed', unit], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=10)


if __name__ == '__main__':
    main()
