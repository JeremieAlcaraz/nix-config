#!/usr/bin/env python3
"""Fixed-target #98 draft; invoke only via newly pinned native Pi capability.
No secrets supplied/rotated, no business writes used as probes, no auto replay.
Import has no effects. #97 archive/job/pins are not reused as mutation consent.
"""
from contextlib import closing
import errno
import fcntl
import hashlib
import json
import os
from pathlib import Path
import pwd
import re
import shutil
import socket
import sqlite3
import stat
import subprocess
import time
import urllib.error
import urllib.request

REPO = Path('/srv/mimirelation/repo')
DATA = Path('/var/lib/mimirelation/pb_data')
WORK = Path('/var/lib/mimirelation-actions-rollout/98-reviewed-actions')
STAGE = Path('/var/lib/mimirelation/actions-98')
OLD_MIGRATIONS = Path('/var/lib/mimirelation/security-migrations')
ENV_FILE = Path('/etc/mimirelation/actions-98.env')
DROPIN = Path('/etc/systemd/system/mimirelation.service.d/60-reviewed-actions.conf')
PB = '/opt/infra/mimirelation/bin/pocketbase'
NODE = '/opt/infra/mimirelation/node/bin/node'
NPM = '/opt/infra/mimirelation/node/bin/npm'
UNIT = 'mimirelation.service'
TIMER = 'mimirelation-restic-backup.timer'
BACKUP = 'mimirelation-restic-backup.service'
ORIGIN = 'https://host.tailnet.example'
HOST = 'host.tailnet.example'
MANIFEST_SHA256 = 'c7ad13b9ede307c182109753d560b446606d4fe33d5b8bb887020c8bb6a50631'
SOURCE = {}
NEW_MIGRATION = '1788084800_reviewed_actions.js'
PROVISION = '1788084710_service_accounts.js'
# Previously executed provisioning source, not its passwords or new authorization.
PROVISION_SHA256 = 'd2938564b79525f9ccfb76a68c9ebc973e8f8cd088efc16fe76d2e841fd6648d'

class Refused(Exception):
    pass

def require(value, code):
    if not value:
        raise Refused(code)

def run(args, label, timeout=120, env=None, cwd=None):
    try:
        p = subprocess.run(args, capture_output=True, text=True, timeout=timeout, env=env, cwd=cwd)
    except (OSError, subprocess.TimeoutExpired):
        raise Refused(label + '_unavailable_or_timeout') from None
    require(p.returncode == 0, label + '_failed')
    return p.stdout  # retained on host; never included in results/errors

def state(unit):
    return run(['systemctl', 'show', '--property=ActiveState', '--value', unit], 'unit_state').strip()

def ctl(action, unit):
    run(['systemctl', action, unit], 'systemctl_' + action)

def no_symlink(path):
    require(not any(p.is_symlink() for p in (path, *path.parents)), 'symlink_path_refused')

def new_file(path, text):
    no_symlink(path)
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    with os.fdopen(fd, 'w') as f:
        f.write(text)
        f.flush()
        os.fsync(f.fileno())

def receipt(doc):
    temporary = WORK / ('receipt-' + str(os.getpid()) + '.tmp')
    new_file(temporary, json.dumps(doc))
    os.replace(temporary, WORK / 'receipt.json')

def read_receipt():
    no_symlink(WORK / 'receipt.json')
    return json.loads((WORK / 'receipt.json').read_text())

def no_writer():
    # Include auxiliary/WAL/storage handles, not just the primary DB inode.
    try:
        p = subprocess.run(['lsof', '-t', '+D', str(DATA)], capture_output=True, text=True, timeout=30)
    except (OSError, subprocess.TimeoutExpired):
        raise Refused('writers_not_proven_absent') from None
    require(p.returncode == 1 and not p.stdout.strip() and not p.stderr.strip(), 'writers_not_proven_absent')
    for port in (5173, 8170, 8181, 8190):
        with socket.socket() as s:
            s.settimeout(2)
            require(s.connect_ex(('127.0.0.1', port)) == errno.ECONNREFUSED, 'listeners_not_proven_absent')

def contain():
    proof = {'applicationInactive': False, 'backupTimerInactive': False, 'writersAndListenersAbsent': False, 'verifiedClosed': False}
    for unit in (UNIT, TIMER):
        try:
            ctl('stop', unit)
        except Exception:
            pass
    for unit, key in ((UNIT, 'applicationInactive'), (TIMER, 'backupTimerInactive')):
        try:
            proof[key] = state(unit) == 'inactive'
        except Exception:
            pass
    try:
        no_writer()
        proof['writersAndListenersAbsent'] = True
    except Exception:
        pass
    proof['verifiedClosed'] = all(proof[k] for k in ('applicationInactive', 'backupTimerInactive', 'writersAndListenersAbsent'))
    return proof

def db_open():
    return closing(sqlite3.connect('file:' + str(DATA / 'data.db') + '?mode=ro', uri=True))

def fingerprints():
    with db_open() as db:
        return {n: hashlib.sha256(json.dumps(db.execute('SELECT * FROM "' + n + '" ORDER BY id').fetchall(), ensure_ascii=True, default=str).encode()).hexdigest()
                for n in ('people', 'timeline_items', 'reminder_deliveries', 'relation_access', '_superusers')}

def verify_source():
    require(SOURCE, 'missing_source_manifest')
    for name, digest in SOURCE.items():
        require(isinstance(name, str) and not name.startswith('/') and '..' not in Path(name).parts and re.fullmatch('[a-f0-9]{64}', digest), 'invalid_source_manifest')
        p = REPO / name
        no_symlink(p)
        require(p.is_file() and hashlib.sha256(p.read_bytes()).hexdigest() == digest, 'reviewed_source_drift')
    for directory in ('pb_migrations', 'security/pb_migrations', 'actions/pb_migrations', 'actions/pb_hooks'):
        require({p.name for p in (REPO / directory).iterdir()} == {Path(n).name for n in SOURCE if str(Path(n).parent) == directory}, 'unexpected_hook_or_migration_source')

def verify_secure_profile():
    require(state(UNIT) == 'active', 'secure_runtime_not_active')
    command = run(['systemctl', 'show', '--property=ExecStart', '--value', UNIT], 'execstart')
    require('process-compose.security.yml' in command and 'process-compose.mimirelation.yml' not in command, 'secure_profile_drift')
    for prop, value in (('User', 'mimirelation'), ('Group', 'mimirelation'), ('WorkingDirectory', str(REPO))):
        require(run(['systemctl', 'show', '--property=' + prop, '--value', UNIT], 'service_identity').strip() == value, 'service_identity_or_directory_drift')
    require(run([PB, '--version'], 'pocketbase_version').strip() == 'pocketbase version 0.38.1', 'pocketbase_version_drift')
    version = run([NODE, '--version'], 'node_version').strip()
    require(re.fullmatch(r'v\d+\.\d+\.\d+', version), 'node_version_invalid')
    require(tuple(map(int, version[1:].split('.'))) >= (22, 23, 1), 'node_version_too_old')

def preflight(login):
    verify_source()
    verify_secure_profile()
    require(state(BACKUP) == 'inactive', 'backup_in_progress')
    require(state(TIMER) == 'active', 'backup_timer_not_active')
    for p in (WORK, STAGE, ENV_FILE, DROPIN):
        no_symlink(p)
        require(not p.exists(), 'activation_destination_exists_no_replay')
    for p in (Path(PB), Path(NODE), DATA / 'data.db', DATA / 'auxiliary.db', OLD_MIGRATIONS / PROVISION):
        no_symlink(p)
        require(p.is_file(), 'missing_prerequisite')
    # Official Node distributions use bin/npm -> ../lib/node_modules/npm/bin/npm-cli.js.
    # Permit that exact known target (or a regular bin/npm), not arbitrary symlink escape.
    npm = Path(NPM).resolve()
    allowed_npm = {Path(NPM), Path(NODE).parent.parent / 'lib/node_modules/npm/bin/npm-cli.js'}
    require(npm in allowed_npm and npm.is_file(), 'npm_binary_target_drift')
    require(npm.stat().st_uid == 0 and npm.stat().st_mode & 0o022 == 0, 'unsafe_npm_binary')
    require(hashlib.sha256((OLD_MIGRATIONS / PROVISION).read_bytes()).hexdigest() == PROVISION_SHA256, 'existing_provision_source_drift')
    for binary in ('lsof', 'sqlite3', 'tar', 'systemctl', 'runuser'):
        require(shutil.which(binary), 'missing_runtime_prerequisite')
    security_env = Path('/etc/mimirelation/security.env')
    no_symlink(security_env)
    require(security_env.stat().st_uid == 0 and security_env.stat().st_mode & 0o077 == 0, 'unsafe_security_configuration')
    entries = dict(line.split('=', 1) for line in security_env.read_text().splitlines() if '=' in line and not line.startswith('#'))
    require(login and entries.get('MIMIRELATION_OWNER_LOGIN') == login and entries.get('MIMIRELATION_PUBLIC_ORIGIN') == ORIGIN, 'verified_owner_or_origin_mismatch')
    require(entries.get('MIMIRELATION_REVIEWED_MIGRATIONS_DIR') == str(OLD_MIGRATIONS), 'existing_migration_configuration_drift')
    with db_open() as db:
        history = {r[0] for r in db.execute('SELECT file FROM _migrations')}
        require(PROVISION in history and '1788084700_personal_access.js' in history and NEW_MIGRATION not in history, 'migration_history_drift')
        names = {r[0] for r in db.execute('SELECT name FROM _collections')}
        require(not names.intersection(('relation_operations', 'relation_proposals')), 'actions_schema_already_present_no_replay')
        require(db.execute('SELECT count(*) FROM _superusers').fetchone()[0] > 0, 'existing_admin_missing')
        for purpose in ('owner', 'relay'):
            require(db.execute('SELECT count(*) FROM relation_access WHERE purpose=? AND active=1', (purpose,)).fetchone()[0] == 1, 'existing_account_drift')
    account = pwd.getpwnam('mimirelation')
    require(account.pw_uid != 0 and account.pw_gid != 0, 'service_account_privilege_drift')
    for directory in (str(REPO), account.pw_dir):
        run(['runuser', '-u', 'mimirelation', '--', '/usr/bin/test', '-w', directory], 'service_install_permission')
    return account

def capture():
    target = WORK / 'reviewed-source'
    target.mkdir(mode=0o700)
    verify_source()
    for name in SOURCE:
        dest = target / name
        dest.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        dest.write_bytes((REPO / name).read_bytes())
        require(hashlib.sha256(dest.read_bytes()).hexdigest() == SOURCE[name], 'source_changed_during_capture')
    return target

def chown_tree(target, account):
    no_symlink(target)
    for base, dirs, files in os.walk(target):
        no_symlink(Path(base))
        os.chown(base, account.pw_uid, account.pw_gid)
        for name in dirs + files:
            p = Path(base) / name
            no_symlink(p)
            os.chown(p, account.pw_uid, account.pw_gid)

def validate_schema():
    with db_open() as db:
        require(db.execute('SELECT count(*) FROM _migrations WHERE file=?', (NEW_MIGRATION,)).fetchone()[0] == 1, 'action_migration_not_applied')
        for name in ('relation_operations', 'relation_proposals'):
            rules = db.execute('SELECT listRule,viewRule,createRule,updateRule,deleteRule FROM _collections WHERE name=?', (name,)).fetchone()
            require(rules == (None,) * 5, 'durable_collections_not_locked')
            require(db.execute('SELECT count(*) FROM "' + name + '"').fetchone()[0] == 0, 'unexpected_action_history_during_activation')
            fields = {r[1] for r in db.execute('PRAGMA table_info("' + name + '")')}
            require({'id', 'key', 'document'} <= fields, 'action_schema_incomplete')
            require(any(r[1] == 'idx_' + name + '_key' and r[2] == 1 for r in db.execute('PRAGMA index_list("' + name + '")')), 'action_unique_key_index_missing')

def verify_stage():
    expected = {}
    for name, digest in SOURCE.items():
        if str(Path(name).parent) in ('pb_migrations', 'security/pb_migrations', 'actions/pb_migrations'):
            expected['migrations/' + Path(name).name] = digest
        elif str(Path(name).parent) == 'actions/pb_hooks':
            expected['hooks/' + Path(name).name] = digest
    expected['hooks/domain.cjs'] = SOURCE['server/actions/domain.cjs']
    expected['migrations/' + PROVISION] = PROVISION_SHA256
    for relative, digest in expected.items():
        p = STAGE / relative
        no_symlink(p)
        require(p.is_file() and hashlib.sha256(p.read_bytes()).hexdigest() == digest, 'installed_action_source_drift')
    for directory in ('migrations', 'hooks'):
        require({p.name for p in (STAGE / directory).iterdir()} == {Path(n).name for n in expected if str(Path(n).parent) == directory}, 'installed_action_source_extra_file')

def request(path, headers=None, body=None, port=8190):
    headers = dict(headers or {})
    data = None if body is None else json.dumps(body).encode()
    if data is not None:
        headers['Content-Type'] = 'application/json'
    class NoRedirect(urllib.request.HTTPRedirectHandler):
        def redirect_request(self, *args, **kwargs):
            return None
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())
    try:
        with opener.open(urllib.request.Request('http://127.0.0.1:' + str(port) + path, data=data, headers=headers), timeout=10) as r:
            return r.status, r.headers, r.read(65536)
    except urllib.error.HTTPError as e:
        return e.code, e.headers, b''

def internal_checks(login, captured):
    end = time.monotonic() + 120
    while True:
        try:
            if all(request('/api/health', port=p)[0] == 200 for p in (8170, 8190, 5173)):
                break
        except (OSError, ValueError):
            pass
        require(time.monotonic() < end, 'runtime_health_timeout')
        time.sleep(1)
    headers = {'Host': HOST, 'Tailscale-User-Login': login, 'x-mimirelation-client': '1'}
    code, response_headers, raw = request('/api/identity', headers)
    require(code == 200, 'owner_bootstrap_failed')
    identity = json.loads(raw)
    cookie = response_headers.get('Set-Cookie', '').split(';', 1)[0]
    require(cookie and identity.get('csrfToken'), 'owner_session_missing')
    headers.update({'Cookie': cookie, 'Origin': ORIGIN, 'x-mimirelation-csrf': identity['csrfToken']})
    # Only read empty proposal history; no synthetic person/note/reminder/proposal.
    code, _, raw = request('/api/relations/proposal-list', headers, {})
    require(code == 200 and json.loads(raw) == [], 'sdk_and_hooks_read_postflight_failed')
    require(request('/api/identity', {'Host': HOST, 'x-mimirelation-client': '1'})[0] == 401, 'missing_identity_not_denied')
    run([NODE, str(captured / 'scripts/check-vite-module-graph.mjs'), '--base=http://127.0.0.1:5173', '--host=' + HOST, '--minimum=20', '--concurrency=4'], 'vite_module_graph', timeout=120)
    code, _, raw = request('/src/data/actionClient.ts', {'Host': HOST}, port=5173)
    require(code == 200 and re.search(rb'"VITE_MIMIRELATION_ACTIONS"\s*:\s*"1"', raw), 'frontend_actions_flag_missing')
    return {'sdkHooksRead': True, 'frontendActionsFlag': True, 'moduleGraph': True, 'missingIdentityDenied': True}

def prepare_work():
    for p in (WORK.parent, WORK):
        no_symlink(p)
        if not p.exists():
            p.mkdir(mode=0o700)
        info = p.stat()
        require(info.st_uid == 0 and info.st_mode & 0o077 == 0, 'unsafe_rollout_directory')

def activate(login):
    account = preflight(login)
    prepare_work()
    doc = {'status': 'preparing', 'target': 'jasmine', 'ctid': 157, 'snapshotValidated': False, 'applicationStopIssued': False, 'timerWasActive': True}
    receipt(doc)
    try:
        ctl('stop', TIMER)
        require(state(BACKUP) == 'inactive', 'backup_race_before_writer_stop')
        doc['applicationStopIssued'] = True
        receipt(doc)
        ctl('stop', UNIT)
        require(state(UNIT) == 'inactive', 'application_not_stopped')
        no_writer()
        before = fingerprints()
        captured = capture()
        env = dict(os.environ, POCKETBASE_BINARY=PB, TMPDIR=str(WORK), COPYFILE_DISABLE='1')
        archive = WORK / 'before-actions.tar.gz'
        report = json.loads(run([NODE, str(captured / 'scripts/snapshot-pocketbase.mjs'), '--source', str(DATA), '--output', str(archive), '--runtime-metadata', '/var/lib/mimirelation/runtime/pocketbase.json', '--confirm-stopped'], 'snapshot', env=env))
        validation = json.loads(run([NODE, str(captured / 'scripts/validate-pocketbase-snapshot.mjs'), '--archive', str(archive)], 'isolated_restore', env=env))
        require(report.get('ok') and validation.get('ok') and report['sha256'] == validation['sha256'], 'snapshot_or_restore_invalid')
        doc.update(status='snapshot_validated', snapshotValidated=True, archiveSha256=report['sha256'])
        receipt(doc)
        no_writer()
        # No lifecycle scripts; exact committed lock/local SDK archives. Stop first
        # because npm ci removes node_modules, even if installation subsequently fails.
        run(['runuser', '-u', 'mimirelation', '--', '/usr/bin/env', '-i', 'HOME=' + account.pw_dir,
             'PATH=/opt/infra/mimirelation/node/bin:/usr/bin:/bin', 'LC_ALL=C', 'NPM_CONFIG_REGISTRY=https://registry.npmjs.org',
             NPM, 'ci', '--ignore-scripts', '--no-audit', '--no-fund'], 'dependency_install', timeout=600, cwd=str(REPO))
        run([NODE, str(captured / 'scripts/prepare-action-sources.mjs'), str(STAGE)], 'action_source_staging')
        # Preserve historical provisioning source, but it is already applied and
        # must never reprovision/rotate accounts. Existing #97 directory untouched.
        shutil.copyfile(OLD_MIGRATIONS / PROVISION, STAGE / 'migrations' / PROVISION)
        chown_tree(STAGE, account)
        verify_stage()
        empty_hooks = WORK / 'no-hooks'
        empty_hooks.mkdir(mode=0o700)
        run([PB, 'migrate', 'up', '--dir=' + str(DATA), '--migrationsDir=' + str(STAGE / 'migrations'), '--hooksDir=' + str(empty_hooks), '--automigrate=false'], 'action_migration', env=env)
        validate_schema()  # PB 0.38.1 may print a migration error and still exit 0.
        require(before == fingerprints(), 'business_or_accounts_changed_during_migration')
        chown_tree(DATA, account)
        doc['status'] = 'migrated'
        receipt(doc)
        new_file(ENV_FILE, 'MIMIRELATION_ACTIONS=1\nVITE_MIMIRELATION_ACTIONS=1\nMIMIRELATION_REVIEWED_MIGRATIONS_DIR=' + str(STAGE / 'migrations') + '\nPOCKETBASE_HOOKS_DIR=' + str(STAGE / 'hooks') + '\n')
        new_file(DROPIN, '[Service]\nEnvironmentFile=' + str(ENV_FILE) + '\n')
        verify_source()
        run(['systemctl', 'daemon-reload'], 'daemon_reload')
        ctl('start', UNIT)
        doc.update(status='actions_started_pending_browser', internalChecks=internal_checks(login, captured))
        receipt(doc)
        return doc
    except Exception as error:
        code = error.args[0] if isinstance(error, Refused) else 'unexpected_activation_failure'
        if doc['applicationStopIssued']:
            proof = contain()
            doc.update(status='failed_held_closed' if proof['verifiedClosed'] else 'containment_unverified', containment=proof, error=code)
        else:
            try:
                ctl('start', TIMER)
                doc.update(status='refused_before_writer_stop', error=code)
            except Exception:
                doc.update(status='timer_restore_unverified', error=code)
        receipt(doc)
        return doc

def main(payload):
    global SOURCE
    os.umask(0o077)
    require(os.geteuid() == 0 and socket.gethostname() == 'jasmine', 'wrong_target')
    require(set(payload) <= {'phase', 'sourceManifest', 'ownerLogin', 'browserPostflightPassed'}, 'unexpected_payload')
    manifest = payload.get('sourceManifest', '')
    require(isinstance(manifest, str) and hashlib.sha256(manifest.encode()).hexdigest() == MANIFEST_SHA256, 'manifest_mismatch')
    SOURCE = json.loads(manifest)
    phase = payload.get('phase')
    require(phase in ('preflight', 'activate', 'status', 'finish'), 'invalid_phase')
    if phase == 'status':
        return read_receipt() if WORK.exists() else {'status': 'not_started', 'target': 'jasmine', 'ctid': 157}
    login = payload.get('ownerLogin', '')
    require(isinstance(login, str) and re.fullmatch(r'[A-Za-z0-9._+@-]{1,255}', login) and '@' in login, 'invalid_verified_owner')
    if phase == 'preflight':
        preflight(login)
        return {'status': 'preflight_ready', 'target': 'jasmine', 'ctid': 157}
    no_symlink(Path('/run/mimirelation-actions-98.lock'))
    with open('/run/mimirelation-actions-98.lock', 'a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if phase == 'activate':
            return activate(login)
        doc = read_receipt()
        require(doc['status'] == 'actions_started_pending_browser' and doc['snapshotValidated'], 'finish_requires_activation')
        require(payload.get('browserPostflightPassed') is True, 'browser_postflight_required')
        verify_source()
        verify_stage()
        verify_secure_profile()
        no_symlink(ENV_FILE)
        no_symlink(DROPIN)
        require(DROPIN.read_text() == '[Service]\nEnvironmentFile=' + str(ENV_FILE) + '\n', 'actions_dropin_drift')
        require(ENV_FILE.read_text() == 'MIMIRELATION_ACTIONS=1\nVITE_MIMIRELATION_ACTIONS=1\nMIMIRELATION_REVIEWED_MIGRATIONS_DIR=' + str(STAGE / 'migrations') + '\nPOCKETBASE_HOOKS_DIR=' + str(STAGE / 'hooks') + '\n', 'actions_configuration_drift')
        ctl('start', TIMER)
        require(state(TIMER) == 'active', 'backup_timer_resume_unverified')
        doc['status'] = 'complete'
        receipt(doc)
        return doc

if __name__ == '__main__':
    try:
        print(json.dumps(main(globals().get('APPROVED_PAYLOAD', {}))))
    except Exception as error:
        print(json.dumps({'status': 'refused', 'target': 'jasmine', 'ctid': 157, 'error': error.args[0] if isinstance(error, Refused) else 'job_failed_or_locked'}))
