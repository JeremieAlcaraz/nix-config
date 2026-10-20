#!/usr/bin/env python3
"""Reviewed fixed-target #97 job. No arbitrary commands/paths; secrets via stdin.
Invocation only through the pinned Pi tool. Importing this module performs no I/O.
Failure after writer stop holds access closed; no automatic legacy restart/replay.
"""
from contextlib import closing
import fcntl
import hashlib
import json
import os
from pathlib import Path
import pwd
import shutil
import socket
import sqlite3
import stat
import subprocess
import tarfile
import time
import urllib.error
import urllib.request

REPO = Path('/srv/mimirelation/repo')
DATA = Path('/var/lib/mimirelation/pb_data')
WORK = Path('/var/lib/mimirelation-security-rollout/97-reviewed-access')
CREDS = Path('/etc/mimirelation/credentials')
ENV_FILE = Path('/etc/mimirelation/security.env')
DROPIN = Path('/etc/systemd/system/mimirelation.service.d/50-reviewed-security.conf')
MIGRATIONS = Path('/var/lib/mimirelation/security-migrations')
PB = '/opt/infra/mimirelation/bin/pocketbase'
NODE = '/opt/infra/mimirelation/node/bin/node'
UNIT = 'mimirelation.service'
TIMER = 'mimirelation-restic-backup.timer'
BACKUP = 'mimirelation-restic-backup.service'
ORIGIN = 'https://host.tailnet.example'
HOST = 'host.tailnet.example'
EMAILS = {'owner': 'owner@mimirelation.invalid', 'relay': 'relay@mimirelation.invalid'}
# Replaced only during reviewed packaging; pinned into the approved job digest.
CORE_MANIFEST_SHA256 = 'f470a9d57c2d455a5c796257c1ca532bf2ed0566f1235f9b741d8c3e0202c309'
CORE_SHA256 = {}

PROVISION = r'''migrate((app) => {
  app.runInTransaction((tx) => {
    const collection = tx.findCollectionByNameOrId("relation_access");
    for (const purpose of ["owner", "relay"]) {
      const existing = tx.findRecordsByFilter("relation_access", "purpose = {:purpose}", "", 2, 0, {purpose});
      if (existing.length !== 0) throw new Error("Refusing existing service-account provisioning");
      const raw = $os.readFile("/etc/mimirelation/credentials/" + purpose + "-password");
      const password = (typeof raw === "string" ? raw : String.fromCharCode.apply(null, raw)).trim();
      if (password.length < 20 || password.length > 128) throw new Error("Invalid private credential shape");
      const record = new Record(collection);
      record.set("email", purpose + "@mimirelation.invalid");
      record.set("purpose", purpose);
      record.set("active", true);
      record.setPassword(password);
      tx.save(record);
    }
  });
}, () => { throw new Error("Restore reviewed stopped snapshot; no automatic account rollback"); });
'''

class RolloutError(Exception):
    pass


def require(condition, code):
    if not condition:
        raise RolloutError(code)


def run(args, label, timeout=120, env=None):
    """Never emit child stdout/stderr or argv, including validation failures."""
    try:
        result = subprocess.run(args, capture_output=True, text=True, timeout=timeout, env=env)
    except (OSError, subprocess.TimeoutExpired):
        raise RolloutError(label + '_unavailable_or_timeout') from None
    require(result.returncode == 0, label + '_failed')
    return result.stdout


def systemctl(action, unit):
    return run(['systemctl', action, unit], 'systemctl_' + action)


def state(unit):
    return run(['systemctl', 'show', '--property=ActiveState', '--value', unit], 'unit_state').strip()


def private_dir(path):
    if path.exists():
        info = path.lstat()
        require(stat.S_ISDIR(info.st_mode) and not path.is_symlink() and info.st_uid == 0 and info.st_mode & 0o077 == 0, 'unsafe_existing_private_directory')
    else:
        path.mkdir(mode=0o700, parents=True)
        os.chmod(path, 0o700)


def write_new(path, value, uid=0, gid=0):
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    with os.fdopen(fd, 'w') as file:
        file.write(value)
        file.flush()
        os.fsync(file.fileno())
    os.chown(path, uid, gid)


def receipt(value):
    temporary = WORK / ('receipt-' + str(os.getpid()) + '.tmp')
    write_new(temporary, json.dumps(value))
    os.replace(temporary, WORK / 'receipt.json')


def no_writer():
    result = subprocess.run(['lsof', '-t', '--', str(DATA / 'data.db')], capture_output=True, text=True)
    require(result.returncode == 1 and not result.stdout.strip(), 'writer_not_proven_stopped')
    for port in (5173, 8170, 8181, 8190):
        sock = socket.socket()
        try:
            require(sock.connect_ex(('127.0.0.1', port)) != 0, 'application_listener_still_present')
        finally:
            sock.close()


def contain_and_verify():
    proof = {'applicationInactive': False, 'backupTimerInactive': False,
             'writersAndListenersAbsent': False, 'verifiedClosed': False, 'errors': []}
    for unit, label in ((UNIT, 'application'), (TIMER, 'backup_timer')):
        try:
            systemctl('stop', unit)
        except Exception:
            proof['errors'].append(label + '_stop_failed')
    for unit, key in ((UNIT, 'applicationInactive'), (TIMER, 'backupTimerInactive')):
        try:
            proof[key] = state(unit) == 'inactive'
        except Exception:
            proof['errors'].append('containment_state_check_failed')
    try:
        no_writer()
        proof['writersAndListenersAbsent'] = True
    except Exception:
        proof['errors'].append('writers_or_listeners_not_proven_absent')
    proof['verifiedClosed'] = all(proof[key] for key in
        ('applicationInactive', 'backupTimerInactive', 'writersAndListenersAbsent'))
    return proof


def record_fingerprints():
    with closing(sqlite3.connect('file:' + str(DATA / 'data.db') + '?mode=ro', uri=True)) as db:
        return {name: hashlib.sha256(json.dumps(db.execute('SELECT * FROM "' + name + '" ORDER BY id').fetchall(), ensure_ascii=True, default=str).encode()).hexdigest()
                for name in ('people', 'timeline_items', 'reminder_deliveries')}


def capture_reviewed_source():
    captured = WORK / 'reviewed-source'
    captured.mkdir(mode=0o700)
    for relative, expected in CORE_SHA256.items():
        content = (REPO / relative).read_bytes()
        require(hashlib.sha256(content).hexdigest() == expected, 'source_changed_during_capture')
        destination = captured / relative
        destination.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        destination.write_bytes(content)
    return captured


def preflight():
    require(os.geteuid() == 0 and socket.gethostname() == 'jasmine', 'wrong_target')
    for binary in (PB, NODE, '/usr/bin/python3'):
        require(Path(binary).is_file(), 'missing_runtime_binary')
    for name in ('lsof', 'sqlite3', 'tar', 'systemctl'):
        require(shutil.which(name) is not None, 'missing_snapshot_prerequisite')
    require(run([PB, '--version'], 'pocketbase_version').strip() == 'pocketbase version 0.38.1', 'pocketbase_version_drift')
    require(bool(CORE_SHA256), 'missing_reviewed_source_manifest')
    for relative, expected in CORE_SHA256.items():
        file = REPO / relative
        require(file.is_file() and not file.is_symlink() and hashlib.sha256(file.read_bytes()).hexdigest() == expected, 'reviewed_source_drift')
    for directory in ('pb_migrations', 'security/pb_migrations'):
        expected_names = {Path(name).name for name in CORE_SHA256 if str(Path(name).parent) == directory}
        require({file.name for file in (REPO / directory).iterdir()} == expected_names, 'unexpected_migration_source')
    for file in (DATA / 'data.db', DATA / 'auxiliary.db'):
        require(file.is_file() and not file.is_symlink(), 'missing_durable_database')
    # Production must not receive test bootstrap hooks or a new throwaway admin.
    # An absent existing admin can trigger the built-in installer on serve.
    with closing(sqlite3.connect('file:' + str(DATA / 'data.db') + '?mode=ro', uri=True)) as db:
        require(db.execute('SELECT count(*) FROM _superusers').fetchone()[0] > 0, 'existing_admin_missing_installer_risk')
    require(state(UNIT) == 'active', 'legacy_runtime_not_active')
    command = run(['systemctl', 'show', '--property=ExecStart', '--value', UNIT], 'execstart')
    require('process-compose.mimirelation.yml' in command and 'process-compose.security.yml' not in command, 'unexpected_runtime_profile')
    for destination in (WORK, CREDS, ENV_FILE, DROPIN, MIGRATIONS):
        require(not destination.exists() and not destination.is_symlink(), 'activation_destination_already_exists')
    probe = socket.socket()
    try:
        require(probe.connect_ex(('127.0.0.1', 8190)) != 0, 'gateway_port_occupied')
    finally:
        probe.close()
    account = pwd.getpwnam('mimirelation')
    return account


def request(base, path, headers=None, body=None):
    data = None if body is None else json.dumps(body).encode()
    supplied = dict(headers or {})
    if data is not None:
        supplied['Content-Type'] = 'application/json'
    req = urllib.request.Request(base + path, headers=supplied, data=data)
    class NoRedirect(urllib.request.HTTPRedirectHandler):
        def redirect_request(self, *args, **kwargs):
            return None
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())
    try:
        with opener.open(req, timeout=10) as response:
            return response.status, json.loads(response.read(64_000))
    except urllib.error.HTTPError as error:
        return error.code, None


def wait_health(base, timeout=90):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        try:
            status_code, _ = request(base, '/api/health')
            if status_code == 200:
                return
        except (OSError, ValueError):
            pass
        time.sleep(1)
    raise RolloutError('runtime_health_timeout')


def internal_postflight(owner_login):
    wait_health('http://127.0.0.1:8170')
    wait_health('http://127.0.0.1:8190')
    headers = {'Host': HOST, 'Tailscale-User-Login': owner_login, 'x-mimirelation-client': '1'}
    with closing(sqlite3.connect('file:' + str(DATA / 'data.db') + '?mode=ro', uri=True)) as db:
        owner_id = db.execute('SELECT id FROM relation_access WHERE purpose=? AND active=1', ('owner',)).fetchone()[0]
    code, identity = request('http://127.0.0.1:8190', '/api/identity', headers)
    require(code == 200 and identity.get('actorId') == owner_id, 'canonical_owner_bootstrap_failed')
    for fake_headers, expected_status in (({'Host': HOST}, 401), ({'Host': HOST, 'Tailscale-User-Login': 'not-owner@example.invalid'}, 403)):
        code, _ = request('http://127.0.0.1:8190', '/api/identity', fake_headers)
        require(code == expected_status, 'identity_denial_failed')
    for collection in ('people', 'timeline_items', 'reminder_deliveries'):
        code, data = request('http://127.0.0.1:8170', '/api/collections/' + collection + '/records?perPage=1&fields=__security_probe__')
        require(code in (200, 403) and (code == 403 or data.get('items') == []), 'anonymous_data_access_not_denied')
    wait_health('http://127.0.0.1:5173')
    return {'ownerBootstrap': True, 'canonicalActor': True, 'missingIdentityDenied': True, 'otherIdentityDenied': True, 'anonymousPocketbaseDenied': True}


def activate(payload):
    account = preflight()
    login = payload.get('ownerLogin', '')
    require(isinstance(login, str) and '@' in login and len(login) < 256 and all(33 <= ord(c) <= 126 for c in login), 'invalid_verified_owner_login')
    passwords = payload.get('passwords', {})
    require(set(passwords) == {'owner', 'relay'}, 'missing_private_credentials')
    for value in passwords.values():
        require(isinstance(value, str) and 20 <= len(value) <= 128 and value.isascii() and value.isalnum(), 'invalid_private_credential_shape')
    require(passwords['owner'] != passwords['relay'], 'credentials_not_distinct')
    # Must fail before stopping a writer if a scheduled backup is in flight.
    require(state(BACKUP) == 'inactive', 'backup_in_progress_wait_before_activation')
    private_dir(WORK)
    journal = {'status': 'preparing', 'target': 'jasmine', 'ctid': 157, 'snapshotValidated': False, 'applicationStopIssued': False, 'timerWasActive': state(TIMER) == 'active'}
    receipt(journal)
    try:
        systemctl('stop', TIMER)
        require(state(BACKUP) == 'inactive', 'backup_started_during_timer_suspend')
        journal['applicationStopIssued'] = True
        receipt(journal)
        systemctl('stop', UNIT)
        require(state(UNIT) == 'inactive', 'writer_unit_not_inactive')
        no_writer()
        journal['status'] = 'writers_stopped'
        receipt(journal)
        before = record_fingerprints()
        captured = capture_reviewed_source()
        archive = WORK / 'before-security.tar.gz'
        env = dict(os.environ, POCKETBASE_BINARY=PB, TMPDIR=str(WORK), COPYFILE_DISABLE='1')
        report = json.loads(run([NODE, str(captured / 'scripts/snapshot-pocketbase.mjs'), '--source', str(DATA), '--output', str(archive), '--runtime-metadata', '/var/lib/mimirelation/runtime/pocketbase.json', '--confirm-stopped'], 'snapshot', env=env))
        validation = json.loads(run([NODE, str(captured / 'scripts/validate-pocketbase-snapshot.mjs'), '--archive', str(archive)], 'snapshot_restore_validation', env=env))
        require(report.get('ok') and validation.get('ok') and report['sha256'] == validation['sha256'], 'snapshot_validation_mismatch')
        journal.update(status='snapshot_validated', snapshotValidated=True, archive=str(archive), archiveSha256=report['sha256'])
        receipt(journal)
        no_writer()
        CREDS.mkdir(mode=0o700)
        os.chown(CREDS, account.pw_uid, account.pw_gid)
        for purpose, password in passwords.items():
            write_new(CREDS / (purpose + '-password'), password + '\n', account.pw_uid, account.pw_gid)
        run([NODE, str(captured / 'scripts/prepare-security-migrations.mjs'), str(MIGRATIONS)], 'reviewed_migration_staging')
        write_new(MIGRATIONS / '1788084710_service_accounts.js', PROVISION)
        os.chmod(MIGRATIONS / '1788084710_service_accounts.js', 0o644)
        for base, dirs, files in os.walk(MIGRATIONS):
            os.chown(base, account.pw_uid, account.pw_gid)
            for name in files:
                os.chown(Path(base) / name, account.pw_uid, account.pw_gid)
        empty_hooks = WORK / 'no-hooks'
        empty_hooks.mkdir(mode=0o700)
        run([PB, 'migrate', 'up', '--dir=' + str(DATA), '--migrationsDir=' + str(MIGRATIONS), '--hooksDir=' + str(empty_hooks), '--automigrate=false'], 'security_migration', env=env)
        require(before == record_fingerprints(), 'personal_records_changed_during_migration')
        journal['status'] = 'migrated'
        receipt(journal)
        # CLI migration ran as root; restore service ownership without touching unrelated paths.
        for base, dirs, files in os.walk(DATA):
            os.chown(base, account.pw_uid, account.pw_gid)
            for name in files:
                target = Path(base) / name
                require(not target.is_symlink(), 'unexpected_data_symlink')
                os.chown(target, account.pw_uid, account.pw_gid)
        env_text = '\n'.join([
            'MIMIRELATION_PUBLIC_ORIGIN=' + ORIGIN, 'MIMIRELATION_OWNER_LOGIN=' + login,
            'MIMIRELATION_OWNER_EMAIL=' + EMAILS['owner'], 'MIMIRELATION_RELAY_EMAIL=' + EMAILS['relay'],
            'MIMIRELATION_OWNER_PASSWORD_FILE=' + str(CREDS / 'owner-password'),
            'MIMIRELATION_RELAY_PASSWORD_FILE=' + str(CREDS / 'relay-password'),
            'MIMIRELATION_REVIEWED_MIGRATIONS_DIR=' + str(MIGRATIONS), 'MIMIRELATION_GATEWAY_PORT=8190',
            'MIMIRELATION_DATA_DIR=' + str(DATA), 'MIMIRELATION_RUNTIME_DIR=/var/lib/mimirelation/runtime',
            'MIMIRELATION_POCKETBASE_PORT=8170', 'MIMIRELATION_WEB_PORT=5173',
            'POCKETBASE_BINARY=' + PB, 'POCKETBASE_HOOKS_DIR=', '',
        ])
        write_new(ENV_FILE, env_text)
        DROPIN.parent.mkdir(mode=0o755, parents=True, exist_ok=True)
        write_new(DROPIN, (captured / 'security/mimirelation-security.conf.example').read_text())
        # Live development source stays mirrored, but must still be the reviewed
        # graph at cutover. Snapshot/migration code above uses immutable captures.
        for relative, expected in CORE_SHA256.items():
            require(hashlib.sha256((REPO / relative).read_bytes()).hexdigest() == expected, 'source_changed_before_cutover')
        run(['systemctl', 'daemon-reload'], 'daemon_reload')
        systemctl('start', UNIT)
        journal.update(status='secure_started_pending_browser', internalChecks=internal_postflight(login))
        receipt(journal)
        return journal
    except Exception as error:
        # Never reopen legacy rules or restart old profile, even on snapshot failure.
        if journal['applicationStopIssued']:
            journal['containment'] = contain_and_verify()
        else:
            # A timer race must not interrupt the already-running backup/app.
            if journal['timerWasActive']:
                try:
                    systemctl('start', TIMER)
                except RolloutError:
                    pass
        outcome = 'refused_before_writer_stop'
        if journal['applicationStopIssued']:
            outcome = 'failed_held_closed' if journal['containment']['verifiedClosed'] else 'containment_unverified'
        journal.update(status=outcome, error=error.args[0] if isinstance(error, RolloutError) else 'unexpected_rollout_failure')
        receipt(journal)
        return journal


def main(payload):
    global CORE_SHA256
    os.umask(0o077)
    manifest = payload.get('sourceManifest', '')
    require(isinstance(manifest, str) and hashlib.sha256(manifest.encode()).hexdigest() == CORE_MANIFEST_SHA256, 'reviewed_manifest_mismatch')
    CORE_SHA256 = json.loads(manifest)
    require(payload.get('phase') in ('preflight', 'activate', 'status', 'finish'), 'invalid_phase')
    require(os.geteuid() == 0 and socket.gethostname() == 'jasmine', 'wrong_target')
    phase = payload['phase']
    if phase == 'preflight':
        preflight()
        return {'status': 'preflight_ready', 'target': 'jasmine', 'ctid': 157, 'applicationStopped': False}
    if phase == 'status':
        return json.loads((WORK / 'receipt.json').read_text()) if (WORK / 'receipt.json').exists() else {'status': 'not_started', 'target': 'jasmine'}
    # Lock outside the work directory so preflight still rejects prior/uncertain jobs.
    with open('/run/mimirelation-security-rollout.lock', 'a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if phase == 'activate':
            return activate(payload)
        result = json.loads((WORK / 'receipt.json').read_text())
        require(result.get('status') == 'secure_started_pending_browser' and result.get('snapshotValidated'), 'finish_requires_successful_activation')
        require(payload.get('browserPostflightPassed') is True, 'browser_postflight_not_confirmed')
        require(state(UNIT) == 'active', 'secure_runtime_not_active')
        command = run(['systemctl', 'show', '--property=ExecStart', '--value', UNIT], 'execstart')
        require('process-compose.security.yml' in command, 'secure_runtime_profile_drift')
        if result.get('timerWasActive'):
            systemctl('start', TIMER)
        result['status'] = 'complete'
        receipt(result)
        return result

if __name__ == '__main__':
    try:
        print(json.dumps(main(globals().get('APPROVED_PAYLOAD', {}))))
    except Exception as error:
        code = error.args[0] if isinstance(error, RolloutError) else 'job_failed_or_locked'
        print(json.dumps({'status': 'refused', 'error': code, 'target': 'jasmine'}))
