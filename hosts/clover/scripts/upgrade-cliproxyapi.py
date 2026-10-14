#!/usr/bin/env python3
"""Pinned Clover binary delivery. No config migration, auth replacement or automatic replay."""
import base64
import fcntl
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import subprocess
import sys
import tarfile
import time
import urllib.request

BIN = Path('/usr/local/bin/cliproxyapi')
CONFIG = Path('/etc/cliproxyapi/config.yaml')
AUTH = Path('/var/lib/cliproxyapi/auth')
SERVICE = 'cliproxyapi-codex.service'
TIMER = 'cliproxyapi-restic-backup.timer'
STATE = Path('/var/lib/cliproxyapi/deployments/v8.0.29')
STEP = 'preflight'


def digest(path):
    # The just runner may use macOS Python 3.9; file_digest requires 3.11.
    value = hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            value.update(chunk)
    return value.hexdigest()


def run(args, timeout=180, env=None, cwd=None):
    result = subprocess.run(args, capture_output=True, timeout=timeout, env=env, cwd=cwd)
    if result.returncode:
        raise RuntimeError('subprocess-failed')
    return result.stdout


def record(data, phase):
    global STEP
    STEP = phase
    data['phase'] = phase
    temporary = STATE / 'receipt.tmp'
    temporary.write_text(json.dumps(data, sort_keys=True) + '\n')
    temporary.chmod(0o600)
    os.replace(temporary, STATE / 'receipt.json')
    print(json.dumps({'phase': phase}), flush=True)


def validate_restore(root):
    manifest = json.loads((root / 'manifest.json').read_text())
    assert manifest['format'] == 1 and manifest['excluded'] == ['auth/logs']
    assert manifest['file_count'] == len(manifest['entries']) >= 2
    assert not (root / 'auth/logs').exists()
    count = 0
    for entry in manifest['entries']:
        relative = PurePosixPath(entry['path'])
        assert not relative.is_absolute() and '..' not in relative.parts
        path = root / relative
        assert path.resolve().is_relative_to(root.resolve()) and not path.is_symlink()
        assert path.is_file() and path.stat().st_size == entry['size_bytes']
        assert digest(path) == entry['sha256']
        if entry['kind'] == 'json-auth':
            json.loads(path.read_text())
            count += 1
    assert count >= 1 and (root / 'config.yaml').stat().st_size > 0
    return count


def extract_binary(archive, target):
    with tarfile.open(archive, 'r:gz') as tar:
        matches = [m for m in tar.getmembers() if m.name in ('CLIProxyAPI', 'cliproxyapi', 'cli-proxy-api')]
        assert len(matches) == 1
        member = matches[0]
        assert member.isfile() and 0 < member.size < 200_000_000
        with tar.extractfile(member) as stream, target.open('xb') as output:
            shutil.copyfileobj(stream, output)
    target.chmod(0o700)


def replace_legacy_field(text, key, value):
    lines = text.splitlines(keepends=True)
    starts = [i for i, line in enumerate(lines) if re.match(r'^' + re.escape(key) + r':', line)]
    assert len(starts) == 1
    start = starts[0]
    end = next((i for i in range(start + 1, len(lines)) if re.match(r'^[A-Za-z][A-Za-z0-9_-]*:', lines[i])), len(lines))
    return ''.join(lines[:start]) + key + ': ' + value + '\n' + ''.join(lines[end:])


def candidate_config(text, auth):
    # Production remains legacy and byte-identical. Only the private probe copy changes.
    assert not re.search(r'^(server|auth|config-version):', text, re.M)
    for key, value in [('host', '"127.0.0.1"'), ('port', '19768'), ('auth-dir', json.dumps(str(auth))), ('api-keys', '["clover-private-upgrade-probe"]')]:
        text = replace_legacy_field(text, key, value)
    if re.search(r'^logging-to-file:', text, re.M):
        text = replace_legacy_field(text, 'logging-to-file', 'false')
    else:
        text += '\nlogging-to-file: false\n'
    return text


def http_ready(url, process=None):
    for _ in range(40):
        if process is not None and process.poll() is not None:
            raise RuntimeError('candidate-exited')
        try:
            with urllib.request.urlopen(url, timeout=2) as response:
                body = response.read(65536)
                if response.status == 200 and b'CLI Proxy API Server' in body:
                    return
        except Exception:
            pass
        time.sleep(0.5)
    raise RuntimeError('http-not-ready')


def preflight(plan):
    assert os.geteuid() == 0
    assert run(['hostname']).strip() == b'clover'
    assert run(['uname', '-m']).strip() == b'x86_64'
    assert plan['version'] == '8.0.29'
    assert plan['commit'] == '5fc580b1d72d87a7bcfe5cfb6f479c1aea5625b3'
    assert plan['source'] == 'https://host.tailnet.example/jeremiealcaraz/cliproxyapi.git'
    assert plan['artifact'] == 'https://github.com/router-for-me/CLIProxyAPI/releases/download/v8.0.29/CLIProxyAPI_8.0.29_linux_amd64.tar.gz'
    assert plan['artifact_sha256'] == '78a277a5e74495103147a138d530c33d72c17b213d2538e474b1860eb3c4bc34'
    assert plan['previous_binary_sha256'] == 'e3f952d10a9e9d20f4221decee8c8cf48bbfe56e7af4f1445aa8fc3f81711f80'
    assert not BIN.is_symlink() and digest(BIN) == plan['previous_binary_sha256']
    assert not CONFIG.is_symlink() and not AUTH.is_symlink()
    assert CONFIG.is_file() and AUTH.is_dir()
    run(['systemctl', 'is-active', '--quiet', SERVICE])
    run(['systemctl', 'is-active', '--quiet', TIMER])
    backup = subprocess.run(['systemctl', 'is-active', 'cliproxyapi-restic-backup.service'], capture_output=True)
    assert backup.stdout.strip() == b'inactive'
    assert run(['systemctl', 'show', '-p', 'Result', '--value', 'cliproxyapi-restic-backup.service']).strip() == b'success'
    assert Path('/usr/local/libexec/clover-prepare-backup').is_file()
    assert Path('/etc/clover/cliproxyapi-restic-backup.env').is_file()
    for executable in ['restic', 'rclone', 'curl']:
        assert shutil.which(executable)
    assert shutil.disk_usage('/var/lib/cliproxyapi').free > 1_000_000_000
    # Reject unsupported config layouts before pausing any writer.
    candidate_config(CONFIG.read_text(), Path('/var/tmp/clover-probe/auth'))
    assert not STATE.exists(), 'existing-operation-requires-status-only'


def backup_environment():
    content = run(['bash', '-c', 'set -a; source /etc/clover/cliproxyapi-restic-backup.env; env -0'])
    env = dict(os.environ)
    env.update(item.decode().split('=', 1) for item in content.split(b'\0') if item)
    assert env['RESTIC_REPOSITORY'] == 'rclone:gdrive_crocus:clover-cliproxyapi'
    assert env['BACKUP_SOURCE'] == '/var/lib/clover-backup/cliproxyapi'
    assert env['LIVE_CONFIG'] == str(CONFIG) and env['LIVE_AUTH'] == str(AUTH)
    assert env['RESTIC_PASSWORD_FILE'] == '/root/.config/restic/clover-cliproxyapi-password'
    return env


def apply(plan):
    preflight(plan)
    os.umask(0o077)
    STATE.mkdir(parents=True, mode=0o700)
    data = {'release': plan, 'configuration_sha256': digest(CONFIG), 'old_binary_sha256': digest(BIN)}
    swapped = False
    stopped = False
    timer_paused = False
    record(data, 'prepared')
    try:
        archive = STATE / 'release.tar.gz'
        run(['curl', '--fail', '--silent', '--show-error', '--location', '--proto', '=https', '--proto-redir', '=https', '--max-time', '180', '--output', str(archive), plan['artifact']], timeout=190)
        assert archive.stat().st_size == plan['artifact_size'] and digest(archive) == plan['artifact_sha256']
        candidate = STATE / 'candidate'
        extract_binary(archive, candidate)
        version = run([str(candidate), '-h']).splitlines()[0]
        assert b'Version: 8.0.29,' in version and b'Commit: 5fc580b1' in version
        data['candidate_binary_sha256'] = digest(candidate)
        shutil.copy2(BIN, STATE / 'previous-binary')
        assert digest(STATE / 'previous-binary') == data['old_binary_sha256']
        record(data, 'artifact-verified')
        env = backup_environment()
        run(['systemctl', 'stop', TIMER])
        timer_paused = True
        run(['systemctl', 'stop', SERVICE])
        stopped = True
        record(data, 'writer-stopped')
        run(['/usr/local/libexec/clover-prepare-backup', '--config', str(CONFIG), '--auth', str(AUTH), '--destination', env['BACKUP_SOURCE']])
        assert digest(Path(env['BACKUP_SOURCE']) / 'config.yaml') == data['configuration_sha256']
        output = run(['restic', 'backup', env['BACKUP_SOURCE'], '--host', 'clover', '--tag', 'clover', '--tag', 'cliproxyapi', '--tag', 'crocus', '--tag', 'pre-upgrade-8.0.29', '--json'], timeout=600, env=env)
        summaries = [json.loads(line) for line in output.splitlines() if line.strip()]
        ids = [item['snapshot_id'] for item in summaries if item.get('message_type') == 'summary']
        assert len(ids) == 1 and re.fullmatch('[0-9a-f]{64}', ids[0])
        data['snapshot_id'] = ids[0]
        record(data, 'snapshot-created')
        restore = STATE / 'isolated-restore'
        restore.mkdir(mode=0o700)
        run(['restic', 'restore', ids[0], '--target', str(restore)], timeout=600, env=env)
        root = restore / 'var/lib/clover-backup/cliproxyapi'
        data['restored_json_auth_count'] = validate_restore(root)
        assert digest(root / 'config.yaml') == data['configuration_sha256']
        record(data, 'isolated-restore-verified')
        probe = STATE / 'probe'
        probe.mkdir(mode=0o700)
        shutil.copytree(root / 'auth', probe / 'auth')
        config = probe / 'config.yaml'
        config.write_text(candidate_config((root / 'config.yaml').read_text(), probe / 'auth'))
        config.chmod(0o600)
        with (probe / 'private.log').open('wb') as log:
            child = subprocess.Popen([str(candidate), '-config', str(config), '-local-model'], cwd=probe, stdout=log, stderr=log)
            try:
                http_ready('http://127.0.0.1:19768/', child)
                request = urllib.request.Request('http://127.0.0.1:19768/v1/models', headers={'Authorization': 'Bearer clover-private-upgrade-probe'})
                with urllib.request.urlopen(request, timeout=10) as response:
                    models = json.load(response)
                assert isinstance(models.get('data'), list) and models['data']
            finally:
                child.terminate()
                try:
                    child.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    child.kill()
                    child.wait(timeout=10)
        record(data, 'candidate-probe-passed')
        assert digest(CONFIG) == data['configuration_sha256'] and digest(BIN) == data['old_binary_sha256']
        temporary = BIN.with_name('cliproxyapi.new-8.0.29')
        assert not temporary.exists()
        shutil.copyfile(candidate, temporary)
        temporary.chmod(0o755)
        assert digest(temporary) == data['candidate_binary_sha256']
        record(data, 'swap-starting')
        os.replace(temporary, BIN)
        swapped = True
        CONFIG.chmod(0o600)
        record(data, 'binary-swapped')
        run(['systemctl', 'start', SERVICE])
        http_ready('http://127.0.0.1:9768/')
        run(['systemctl', 'is-active', '--quiet', SERVICE])
        assert digest(CONFIG) == data['configuration_sha256'] and digest(BIN) == data['candidate_binary_sha256']
        record(data, 'awaiting-public-postflight')
        # The backup timer resumes only after an explicit successful HTTPS postflight.
    except Exception as error:
        data['failed_phase'] = STEP
        data['error_type'] = type(error).__name__
        if stopped and not swapped:
            run(['systemctl', 'start', SERVICE])
        if timer_paused and not swapped:
            run(['systemctl', 'start', TIMER])
        record(data, 'failed')
        raise


def main():
    action, confirmation, encoded = sys.argv[1:]
    plan = json.loads(base64.b64decode(encoded, validate=True))
    assert action in ['preflight', 'apply', 'status', 'finish']
    if action == 'status':
        print((STATE / 'receipt.json').read_text() if STATE.exists() else '{"phase":"not-started"}')
        return
    if action == 'preflight':
        preflight(plan)
        print('{"preflight":"passed","service_changes":false}')
        return
    assert confirmation == 'clover-v8.0.29'
    lock = open('/run/lock/clover-cliproxyapi-upgrade.lock', 'a')
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    if action == 'finish':
        data = json.loads((STATE / 'receipt.json').read_text())
        assert data['phase'] == 'awaiting-public-postflight' and data['release'] == plan
        assert digest(BIN) == data['candidate_binary_sha256'] and digest(CONFIG) == data['configuration_sha256']
        run(['systemctl', 'is-active', '--quiet', SERVICE])
        run(['systemctl', 'start', TIMER])
        run(['systemctl', 'is-active', '--quiet', TIMER])
        # Remove only the known successful isolated probe/restore, never production auth.
        shutil.rmtree(STATE / 'probe')
        shutil.rmtree(STATE / 'isolated-restore')
        record(data, 'complete')
    else:
        apply(plan)


if __name__ == '__main__':
    try:
        main()
    except Exception as error:
        print(json.dumps({'status': 'refused-or-failed', 'phase': STEP, 'error_type': type(error).__name__}), flush=True)
        sys.exit(1)
