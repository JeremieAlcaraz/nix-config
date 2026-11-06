#!/usr/bin/env python3
"""One-shot Node-only repair for Buttercup; never replays an existing journal."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import time
import urllib.request

ROOT = Path('/opt/infra/mimibook')
JOB = ROOT / 'node-upgrade'
JOURNAL = JOB / 'receipt.json'
TARGET = '22.23.4'
SHA256 = '1805bcd35e6815559bd2eb97db438d3fdb0eb3a5e6a977b7c1badca76337e9ce'
SERVICE = 'mimibook.service'
TIMER = 'mimibook-restic-backup.timer'
BACKUP = 'mimibook-restic-backup.service'


def require(ok, code):
    if not ok:
        raise RuntimeError(code)


def run(*args, cwd=None, timeout=30):
    result = subprocess.run(args, cwd=cwd, capture_output=True, text=True, timeout=timeout)
    require(result.returncode == 0, 'command_failed:' + Path(args[0]).name)
    return result.stdout.strip()


def pins(path):
    return dict(line.split('=', 1) for line in path.read_text().splitlines()
                if line and not line.startswith('#'))


def validate_pins(current, target):
    require(current.get('NODE_VERSION') == '22.14.0', 'unexpected_old_pin')
    require(target.get('NODE_VERSION') == TARGET and target.get('NODE_LINUX_X64_SHA256') == SHA256,
            'unexpected_target_pin')
    other = lambda d: {k: v for k, v in d.items() if k not in ('NODE_VERSION', 'NODE_LINUX_X64_SHA256')}
    require(other(current) == other(target), 'unrelated_pin_drift')


def active(unit):
    return run('systemctl', 'show', unit, '--property=ActiveState', '--value')


def record(state, phase):
    state['phase'] = phase
    state['updated_at'] = time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())
    temp = JOURNAL.with_suffix('.tmp')
    temp.write_text(json.dumps(state, indent=2) + '\n')
    temp.chmod(0o600)
    os.replace(temp, JOURNAL)


def staged_checks(node_root, pnpm_version):
    node = str(node_root / 'bin/node')
    require(run(node, '--version') == 'v' + TARGET, 'new_version_mismatch')
    # These imports neither open application databases nor create a Pi session.
    run('runuser', '-u', 'mimibook', '--', node, '--input-type=module', '-e',
        "import {DatabaseSync} from 'node:sqlite'; import {createAgentSession,ModelRuntime,SessionManager} "
        "from '@earendil-works/pi-coding-agent'; if (![DatabaseSync,createAgentSession,ModelRuntime,SessionManager]"
        ".every(x=>typeof x==='function')) process.exit(2); console.log('sdk-imports-ok')",
        cwd='/srv/mimibook/repo/apps/book-pdf-review/chat')
    run(node, str(node_root / 'lib/node_modules/corepack/dist/corepack.js'),
        'enable', '--install-directory', str(node_root / 'bin'))
    version = run('runuser', '-u', 'mimibook', '--', 'env', 'HOME=/srv/mimibook',
                  'PATH=' + str(node_root / 'bin') + ':/usr/local/bin:/usr/bin:/bin',
                  'COREPACK_HOME=/var/cache/mimibook/corepack', 'COREPACK_ENABLE_NETWORK=0',
                  str(node_root / 'bin/pnpm'), '--version', cwd='/srv/mimibook/repo')
    require(version == pnpm_version, 'pnpm_version_mismatch')


def health():
    for route in ('/__health', '/', '/review/', '/cover/'):
        with urllib.request.urlopen('http://127.0.0.1:8765' + route, timeout=5) as response:
            require(response.status == 200, 'route_failed')
            if route == '/__health':
                data = json.load(response)
                require(data.get('status') == 'ok' and data.get('mode') == 'live', 'health_failed')


def apply():
    require(os.geteuid() == 0, 'root_required')
    require(not JOURNAL.exists(), 'journal_exists_status_only')
    require(run('hostname') == 'buttercup', 'wrong_host')
    validate_pins(pins(ROOT / 'runtime-versions.conf'), pins(JOB / 'runtime-versions.conf'))
    require(run(str(ROOT / 'node/bin/node'), '--version') == 'v22.14.0', 'unexpected_old_runtime')
    require(active(SERVICE) == 'active' and active(BACKUP) == 'inactive', 'service_or_backup_busy')
    require(active(TIMER) == 'active', 'backup_timer_not_active')
    marker = Path('/srv/mimibook/repo/.MIMIBOOK_MUTAGEN_MIRROR')
    require(run('stat', '-c', '%U:%G:%a', str(marker)) == 'root:mimibook:444', 'unsafe_mirror')
    health()
    previous = ROOT / ('node.before-' + TARGET)
    stage = JOB / ('stage-' + TARGET)
    require(not previous.exists() and not stage.exists(), 'destination_exists')
    # Reserve once, before download or any service mutation. Unknown transport => status only.
    fd = os.open(JOURNAL, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    os.close(fd)
    state = {'target': TARGET, 'previous': str(previous), 'backup_timer_was_active': True}
    record(state, 'preparing')
    stage.mkdir(mode=0o755)
    archive = stage / ('node-v' + TARGET + '-linux-x64.tar.xz')
    run('curl', '-fsSL', '--connect-timeout', '15', '--max-time', '180',
        'https://nodejs.org/dist/v' + TARGET + '/' + archive.name, '-o', str(archive), timeout=190)
    require(hashlib.sha256(archive.read_bytes()).hexdigest() == SHA256, 'archive_checksum_mismatch')
    run('tar', '-xJf', str(archive), '-C', str(stage))
    new = stage / ('node-v' + TARGET + '-linux-x64')
    staged_checks(new, pins(JOB / 'runtime-versions.conf')['PNPM_VERSION'])
    state['staged_checks'] = ['archive-sha256', 'node-version', 'sqlite-pi-imports', 'pnpm-offline']
    (JOB / 'runtime-versions.before.conf').write_bytes((ROOT / 'runtime-versions.conf').read_bytes())
    record(state, 'staged')
    try:
        # Suspend only this timer for the short swap, avoiding a backup/service race.
        run('systemctl', 'stop', TIMER)
        require(active(BACKUP) == 'inactive', 'backup_race')
        record(state, 'stopping')
        run('systemctl', 'stop', SERVICE, timeout=60)
        require(active(SERVICE) == 'inactive', 'writer_not_stopped')
        record(state, 'swapping')
        (ROOT / 'node').rename(previous)
        new.rename(ROOT / 'node')
        (ROOT / 'runtime-versions.conf').write_bytes((JOB / 'runtime-versions.conf').read_bytes())
        record(state, 'starting')
        run('systemctl', 'start', SERVICE)
        for attempt in range(45):
            try:
                health()
                break
            except Exception:
                if attempt == 44:
                    raise
                time.sleep(1)
        require(active(SERVICE) == 'active', 'service_not_active')
        require(run(str(ROOT / 'node/bin/node'), '--version') == 'v' + TARGET, 'live_version_mismatch')
        state['routes_ok'] = True
        record(state, 'routes-verified')
    finally:
        # Always restore the timer; never automatically replay or roll back a failed swap.
        run('systemctl', 'start', TIMER)
        require(active(TIMER) == 'active', 'timer_resume_failed')
        state['backup_timer_active'] = True
        record(state, state['phase'])
    record(state, 'complete')
    print(json.dumps(state))


def main():
    mode = sys.argv[1] if len(sys.argv) == 2 else ''
    if mode == 'status':
        print(JOURNAL.read_text() if JOURNAL.exists() else json.dumps({'phase': 'not-started'}))
    elif mode == 'apply':
        try:
            apply()
        except Exception as exc:
            # No stderr/messages/payloads from subprocesses or application routes.
            print(json.dumps({'outcome': 'failed', 'type': type(exc).__name__,
                              'code': str(exc) if type(exc) is RuntimeError else 'unexpected_error',
                              'instruction': 'Inspect status; do not replay apply.'}))
            return 1
    else:
        raise SystemExit('Usage: upgrade-node.py apply|status')
    return 0


if __name__ == '__main__':
    sys.exit(main())
