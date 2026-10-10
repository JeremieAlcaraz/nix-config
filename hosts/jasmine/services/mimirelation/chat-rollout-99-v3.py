#!/usr/bin/env python3
"""Independent chat-only job. Native pinned/interactive transport required.
#98 is reused as inert utility CODE, never execution consent; no migrations.
Failure rollback preserves failed dependencies and never restores personal DB.
"""
import base64
import fcntl
import hashlib
import json
import os
from pathlib import Path
import pwd
import re
import shlex
import socket
import types

HELPER_SHA = 'dc152f55145273d9ab6f9e956cec1cde0aae403cef62c66bbfe82d6411260113'
ORIGINAL_WORK = Path('/var/lib/mimirelation-chat-rollout/99-reviewed-chat')
PREVIOUS_WORK = Path('/var/lib/mimirelation-chat-rollout/99-reviewed-chat-v2')
WORK = Path('/var/lib/mimirelation-chat-rollout/99-reviewed-chat-v3')
ENV = Path('/etc/mimirelation/chat-99-v3.env')
DROPIN = Path('/etc/systemd/system/mimirelation.service.d/76-reviewed-chat-v3.conf')
KEY_DIR = Path('/etc/mimirelation/chat-99')
KEY = KEY_DIR / 'clover-api-key'
ENV_TEXT = 'MIMIRELATION_CHAT=1\nVITE_MIMIRELATION_CHAT=1\nCLOVER_API_KEY_FILE=' + str(KEY) + '\n'
DROPIN_TEXT = '[Service]\nEnvironmentFile=' + str(ENV) + '\n'
H = None


def output(status, **extra):
    return dict(status=status, target='jasmine', ctid=157, **extra)


def current_actions():
    H.verify_stage()
    expected = 'MIMIRELATION_ACTIONS=1\nVITE_MIMIRELATION_ACTIONS=1\nMIMIRELATION_REVIEWED_MIGRATIONS_DIR=/var/lib/mimirelation/actions-98/migrations\nPOCKETBASE_HOOKS_DIR=/var/lib/mimirelation/actions-98/hooks\n'
    for p, text in ((Path('/etc/mimirelation/actions-98.env'), expected),
                    (Path('/etc/systemd/system/mimirelation.service.d/60-reviewed-actions.conf'), '[Service]\nEnvironmentFile=/etc/mimirelation/actions-98.env\n')):
        H.no_symlink(p)
        H.require(p.is_file() and p.stat().st_uid == 0 and p.read_text() == text, 'actions_configuration_drift')
    with H.db_open() as db:
        H.require(db.execute('SELECT count(*) FROM _migrations WHERE file=?', ('1788084800_reviewed_actions.js',)).fetchone()[0] == 1, 'actions_not_installed')
        for name in ('relation_proposals', 'relation_operations'):
            row = db.execute('SELECT listRule,viewRule,createRule,updateRule,deleteRule FROM _collections WHERE name=?', (name,)).fetchone()
            H.require(row == (None,) * 5, 'actions_schema_drift')


def protected_fingerprints():
    result = H.fingerprints()
    with H.db_open() as db:
        for name in ('relation_proposals', 'relation_operations', '_migrations', '_collections'):
            rows = db.execute('SELECT * FROM "' + name + '" ORDER BY 1').fetchall()
            result[name] = hashlib.sha256(json.dumps(rows, default=str).encode()).hexdigest()
    return result


def verify_chat_off():
    # A running #98 gateway authorizes UNKNOWN paths before rejecting them.
    # Anonymous 401 alone is NOT proof of an enabled chat. New #99 enabled is
    # distinguishable: GET404/POST401; new OFF is404/404, legacy is401/401.
    environment = H.run(['systemctl', 'show', '--property=Environment', '--value', H.UNIT], 'environment_metadata')
    configuration = Path('/etc/mimirelation/security.env').read_text()
    configured = shlex.split(environment) + [part for line in configuration.splitlines() if not line.lstrip().startswith('#') for part in shlex.split(line)]
    for flag in ('MIMIRELATION_CHAT', 'VITE_MIMIRELATION_CHAT'):
        H.require(flag + '=1' not in configured, 'chat_flag_already_enabled')
    code, _, source = H.request('/src/components/assistant/AssistantRoot.tsx', {'Host': H.HOST}, port=5173)
    H.require(code == 200 and b'VITE_MIMIRELATION_CHAT' in source, 'frontend_chat_source_unavailable')
    H.require(not re.search(rb'"VITE_MIMIRELATION_CHAT"\s*:\s*"1"', source), 'frontend_chat_already_enabled')
    get = H.request('/assistant-api/chat', {'Host': H.HOST})[0]
    post = H.request('/assistant-api/chat', {'Host': H.HOST}, {})[0]
    H.require((get, post) in ((401, 401), (404, 404)), 'unexpected_chat_route_profile')
    return {'frontendOff': True, 'configuredOff': True, 'legacyGateway': (get, post) == (401, 401)}


def verify_key_destination():
    # Preserve #97's service-owned owner/relay directory entirely.
    H.no_symlink(KEY_DIR)
    H.require(not KEY_DIR.exists(), 'chat_key_directory_exists_no_replay')
    for parent in KEY_DIR.parents:
        info = parent.stat()
        H.require(parent.is_dir() and info.st_uid == 0 and info.st_mode & 0o022 == 0, 'unsafe_chat_key_ancestor')


def provision_key(credential, account):
    verify_key_destination()
    KEY_DIR.mkdir(mode=0o700)  # exclusive; never adopt an existing directory
    os.chown(KEY_DIR, 0, account.pw_gid)
    os.chmod(KEY_DIR, 0o750)
    H.new_file(KEY, credential)
    os.chown(KEY, 0, account.pw_gid)
    os.chmod(KEY, 0o640)
    # Real service-user readability without ever emitting the value.
    H.run(['runuser', '-u', 'mimirelation', '--', '/usr/bin/test', '-r', str(KEY)], 'chat_key_readability')


def preflight():
    H.verify_source()
    H.verify_secure_profile()
    current_actions()
    verify_chat_off()
    for old in (ORIGINAL_WORK, PREVIOUS_WORK, Path('/etc/mimirelation/chat-99.env'), Path('/etc/mimirelation/chat-99-v2.env'), Path('/etc/systemd/system/mimirelation.service.d/70-reviewed-chat.conf'), Path('/etc/systemd/system/mimirelation.service.d/75-reviewed-chat-v2.conf')):
        H.no_symlink(old)
        H.require(not old.exists(), 'previous_attempt_has_state_stop_for_review')
    H.require(H.run([H.NODE, '--version'], 'node_version').strip() == 'v22.23.3', 'node_version_drift')
    H.require(H.state(H.TIMER) == 'active' and H.state(H.BACKUP) == 'inactive', 'backup_not_ready')
    for p in (WORK, ENV, DROPIN, KEY):
        H.no_symlink(p)
        H.require(not p.exists(), 'destination_exists_no_replay')
    modules = H.REPO / 'node_modules'
    H.no_symlink(modules)
    H.require(modules.is_dir(), 'existing_dependencies_missing')
    verify_key_destination()
    account = pwd.getpwnam('mimirelation')
    H.require(account.pw_uid and account.pw_gid, 'unsafe_service_identity')
    return account


def checks():
    # Read-only existing service verification. No contacts/proposals/reminders probes.
    for port in (8170, 8190, 5173):
        H.require(H.request('/api/health', port=port)[0] == 200, 'health_unavailable')
    H.require(H.request('/assistant-api/chat', {'Host': H.HOST})[0] == 404, 'chat_nonpost_exposed')
    H.require(H.request('/assistant-api/chat', {'Host': H.HOST}, {})[0] == 401, 'chat_identity_not_denied')
    code, _, raw = H.request('/src/components/assistant/AssistantRoot.tsx', {'Host': H.HOST}, port=5173)
    H.require(code == 200 and b'VITE_MIMIRELATION_CHAT' in raw and b'"VITE_MIMIRELATION_CHAT":"1"' in raw.replace(b' ', b''), 'frontend_chat_flag_missing')
    H.run([H.NODE, str(H.REPO / 'scripts/check-vite-module-graph.mjs'), '--base=http://127.0.0.1:5173', '--host=' + H.HOST, '--minimum=20', '--concurrency=4'], 'module_graph', timeout=120)
    return {'health': True, 'identityDenied': True, 'frontendChatFlag': True, 'moduleGraph': True}


def restore_off(doc):
    # Only this job's exact configuration and dependency journal may be undone.
    H.ctl('stop', H.UNIT)
    H.require(H.state(H.UNIT) == 'inactive', 'rollback_not_stopped')
    H.no_writer()
    H.verify_source()
    for p, text in ((DROPIN, DROPIN_TEXT), (ENV, ENV_TEXT)):
        H.no_symlink(p)
        if p.exists():
            H.require(p.stat().st_uid == 0 and p.read_text() == text, 'rollback_configuration_drift')
            p.unlink()
    previous = WORK / 'node_modules-before'
    if previous.exists():
        live = H.REPO / 'node_modules'
        H.no_symlink(previous)
        H.no_symlink(live)
        if live.exists():
            live.rename(WORK / 'node_modules-failed')
        previous.rename(live)
    # Keep newly provisioned key private for diagnosis; never overwrite/remove others.
    H.run(['systemctl', 'daemon-reload'], 'rollback_daemon_reload')
    current_actions()
    H.ctl('start', H.UNIT)
    end = H.time.monotonic() + 120
    while True:
        try:
            if all(H.request('/api/health', port=p)[0] == 200 for p in (8170, 8190, 5173)):
                break
        except (OSError, ValueError):
            pass
        H.require(H.time.monotonic() < end, 'rollback_health_timeout')
        H.time.sleep(1)
    H.require(H.request('/assistant-api/chat', {'Host': H.HOST}, {})[0] == 404, 'rollback_chat_not_off')
    H.ctl('start', H.TIMER)
    H.require(H.state(H.TIMER) == 'active', 'rollback_timer_unverified')
    doc.update(status='rolled_back_chat_off', rollbackVerified=True)


def activate(encoded):
    account = preflight()
    credential = base64.b64decode(encoded, validate=True).decode('utf8').strip()
    H.require(8 <= len(credential.encode()) <= 4096 and '\n' not in credential and '\r' not in credential, 'invalid_private_credential')
    H.prepare_work()
    doc = output('preparing', snapshotValidated=False, applicationStopIssued=False)
    H.receipt(doc)
    try:
        H.ctl('stop', H.TIMER)
        H.require(H.state(H.BACKUP) == 'inactive', 'backup_race')
        doc['applicationStopIssued'] = True
        H.receipt(doc)
        H.ctl('stop', H.UNIT)
        H.require(H.state(H.UNIT) == 'inactive', 'application_not_stopped')
        H.no_writer()
        before = protected_fingerprints()
        captured = H.capture()
        env = dict(os.environ, POCKETBASE_BINARY=H.PB, TMPDIR=str(WORK), COPYFILE_DISABLE='1')
        archive = WORK / 'before-chat.tar.gz'
        report = json.loads(H.run([H.NODE, str(captured / 'scripts/snapshot-pocketbase.mjs'), '--source', str(H.DATA), '--output', str(archive), '--runtime-metadata', '/var/lib/mimirelation/runtime/pocketbase.json', '--confirm-stopped'], 'snapshot', env=env))
        restored = json.loads(H.run([H.NODE, str(captured / 'scripts/validate-pocketbase-snapshot.mjs'), '--archive', str(archive)], 'isolated_restore', env=env))
        H.require(report.get('ok') and restored.get('ok') and report['sha256'] == restored['sha256'], 'snapshot_not_validated')
        doc.update(snapshotValidated=True, archiveSha256=report['sha256'])
        H.receipt(doc)
        H.no_writer()
        (H.REPO / 'node_modules').rename(WORK / 'node_modules-before')
        H.receipt(dict(doc, dependencyJournal='old_preserved'))
        H.run(['runuser', '-u', 'mimirelation', '--', '/usr/bin/env', '-i', 'HOME=' + account.pw_dir, 'PATH=/opt/infra/mimirelation/node/bin:/usr/bin:/bin', 'LC_ALL=C', 'NPM_CONFIG_REGISTRY=https://registry.npmjs.org', H.NPM, 'ci', '--ignore-scripts', '--no-audit', '--no-fund'], 'dependency_install', timeout=600, cwd=str(H.REPO))
        H.verify_source()
        provision_key(credential, account)
        credential = None
        # Real private provider acceptance FROM Jasmine, exclusively fake data.
        raw = H.run(['runuser', '-u', 'mimirelation', '--', '/usr/bin/env', '-i', 'HOME=' + account.pw_dir, 'PATH=/opt/infra/mimirelation/node/bin:/usr/bin:/bin', 'CLOVER_API_KEY_FILE=' + str(KEY), H.NODE, str(H.REPO / 'scripts/chat-clover-acceptance.mjs')], 'fictional_clover_acceptance', timeout=180, cwd=str(H.REPO))
        H.require(json.loads(raw).get('ok') is True, 'fictional_clover_acceptance_failed')
        H.require(before == protected_fingerprints(), 'data_accounts_or_schema_changed_before_restart')
        H.new_file(ENV, ENV_TEXT)
        H.new_file(DROPIN, DROPIN_TEXT)
        H.verify_source()
        H.run(['systemctl', 'daemon-reload'], 'daemon_reload')
        H.ctl('start', H.UNIT)
        end = H.time.monotonic() + 120
        while True:
            try:
                verified = checks()
                break
            except Exception:
                H.require(H.time.monotonic() < end, 'internal_postflight_timeout')
                H.time.sleep(2)
        doc.update(status='chat_started_pending_browser', internalChecks=verified, fictionalCloverPassed=True)
        H.receipt(doc)
        return doc
    except Exception:
        doc['error'] = 'chat_activation_failed'
        if doc['applicationStopIssued']:
            try:
                restore_off(doc)
            except Exception:
                proof = H.contain()
                doc.update(status='failed_held_closed' if proof['verifiedClosed'] else 'containment_unverified', containment=proof)
        else:
            try:
                H.ctl('start', H.TIMER)
                doc['status'] = 'refused_before_writer_stop'
            except Exception:
                doc['status'] = 'timer_restore_unverified'
        H.receipt(doc)
        return doc


def main(payload):
    global H
    os.umask(0o077)
    code = base64.b64decode(payload['helper'], validate=True)
    if hashlib.sha256(code).hexdigest() != HELPER_SHA:
        raise ValueError('helper_mismatch')
    H = types.ModuleType('chat99_inert_utilities')
    exec(compile(code, 'chat99_inert_utilities', 'exec'), H.__dict__)
    H.WORK = WORK
    H.require(os.geteuid() == 0 and socket.gethostname() == 'jasmine', 'wrong_target')
    H.require(set(payload) <= {'helper', 'manifest', 'phase', 'credential', 'browserPostflightPassed'}, 'unexpected_payload')
    manifest = payload['manifest']
    # SHA is supplied independently by the native pinned bridge, not mutable argv.
    H.require(hashlib.sha256(manifest.encode()).hexdigest() == globals()['APPROVED_MANIFEST_SHA'], 'manifest_mismatch')
    H.SOURCE = json.loads(manifest)
    phase = payload['phase']
    H.require(phase in ('preflight', 'activate', 'status', 'finish'), 'invalid_phase')
    if phase == 'status':
        return H.read_receipt() if WORK.exists() else output('not_started')
    if phase == 'preflight':
        preflight()
        return output('preflight_ready')
    H.no_symlink(Path('/run/mimirelation-actions-98.lock'))
    with open('/run/mimirelation-actions-98.lock', 'a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if phase == 'activate':
            return activate(payload['credential'])
        doc = H.read_receipt()
        H.require(doc['status'] == 'chat_started_pending_browser' and payload.get('browserPostflightPassed') is True, 'owner_browser_required')
        H.verify_source()
        H.verify_secure_profile()
        current_actions()
        H.require(ENV.read_text() == ENV_TEXT and DROPIN.read_text() == DROPIN_TEXT, 'chat_configuration_drift')
        doc['internalChecks'] = checks()
        H.ctl('start', H.TIMER)
        H.require(H.state(H.TIMER) == 'active', 'backup_timer_unverified')
        doc['status'] = 'complete'
        H.receipt(doc)
        return doc


if __name__ == '__main__':
    try:
        print(json.dumps(main(globals().get('APPROVED_PAYLOAD', {}))))
    except Exception as error:
        code = error.args[0] if H and isinstance(error, H.Refused) and len(error.args) == 1 and re.fullmatch('[a-z_]{1,100}', str(error.args[0])) else 'corrected_chat_job_refused_or_locked'
        print(json.dumps(output('refused', error=code)))
