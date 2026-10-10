#!/usr/bin/env python3
"""Fixed Jasmine Node-only capability. Native loader supplies pinned helper/source.
No CLI transport, installer, dependency install, migration or automatic rollback.
"""
import base64
import fcntl
import hashlib
import json
import os
from pathlib import Path
import platform
import posixpath
import re
import socket
import tarfile
import time
import types
import urllib.request

HELPER_SHA = 'dc152f55145273d9ab6f9e956cec1cde0aae403cef62c66bbfe82d6411260113'
MANIFEST_SHA = 'c7ad13b9ede307c182109753d560b446606d4fe33d5b8bb887020c8bb6a50631'
VERSION = '22.23.3'
ARCHIVE_SHA = 'df450af89261115ef9f9e3830c3eeb2cc9213b63c720b1af623cb5dcbe2e02de'
TOP = 'node-v' + VERSION + '-linux-x64'
URL = 'https://nodejs.org/dist/v' + VERSION + '/' + TOP + '.tar.xz'
INSTALL = Path('/opt/infra/mimirelation/node')
PREVIOUS = INSTALL.with_name('node-before-98')
STAGED = INSTALL.with_name('node-staged-98')
WORK = Path('/var/lib/mimirelation-node-rollout/98-node-22.23.3')
LOCK = Path('/run/mimirelation-actions-98.lock')  # mutually excludes #98 cutover
H = None


def initialize(payload):
    global H
    code = base64.b64decode(payload.get('helper', ''), validate=True)
    if hashlib.sha256(code).hexdigest() != HELPER_SHA:
        raise ValueError('helper_mismatch')
    manifest = payload.get('sourceManifest', '')
    if not isinstance(manifest, str) or hashlib.sha256(manifest.encode()).hexdigest() != MANIFEST_SHA:
        raise ValueError('manifest_mismatch')
    H = types.ModuleType('pinned_node_helpers')
    exec(compile(code, 'pinned-actions-98-helpers', 'exec'), H.__dict__)
    H.SOURCE = json.loads(manifest)
    H.WORK = WORK
    # Only replace the helper's Node minimum gate; all other preflight gates remain.
    H.verify_secure_profile = profile


def tree_proof(root):
    H.no_symlink(root)
    H.require(root.is_dir(), 'node_distribution_missing')
    H.require(root.stat().st_uid == 0 and root.stat().st_mode & 0o022 == 0, 'unsafe_node_root')
    digest = hashlib.sha256()
    for p in sorted(root.rglob('*')):
        info = p.lstat()
        H.require(info.st_uid == 0 and (p.is_symlink() or info.st_mode & 0o022 == 0), 'unsafe_node_distribution')
        relative = str(p.relative_to(root))
        digest.update(relative.encode() + b'\0')
        digest.update(str(info.st_mode).encode() + b'\0')
        if p.is_symlink():
            H.require(p.resolve().is_relative_to(root) and p.resolve().is_file(), 'node_symlink_escape')
            digest.update(os.readlink(p).encode())
        elif p.is_file():
            with p.open('rb') as stream:
                for chunk in iter(lambda: stream.read(1024 * 1024), b''):
                    digest.update(chunk)
        else:
            H.require(p.is_dir(), 'node_special_file')
    H.require((root / 'bin/node').is_file(), 'node_binary_missing')
    for name in ('npm', 'npx'):
        H.require((root / 'bin' / name).resolve().is_relative_to(root), 'npm_symlink_escape')
        H.require((root / 'bin' / name).is_file(), 'npm_binary_missing')
    return digest.hexdigest()


def version(root):
    return H.run([str(root / 'bin/node'), '--version'], 'node_version').strip()


def config_proof():
    proof = {}
    for p in (Path('/etc/mimirelation/security.env'), Path('/etc/systemd/system/mimirelation.service.d/50-reviewed-security.conf')):
        H.no_symlink(p)
        H.require(p.is_file() and p.stat().st_uid == 0 and p.stat().st_mode & 0o022 == 0, 'unsafe_secure_configuration')
        proof[str(p)] = hashlib.sha256(p.read_bytes()).hexdigest()
    return proof


def profile():
    H.require(H.state(H.UNIT) == 'active', 'secure_runtime_not_active')
    command = H.run(['systemctl', 'show', '--property=ExecStart', '--value', H.UNIT], 'execstart')
    H.require('process-compose.security.yml' in command and 'process-compose.mimirelation.yml' not in command, 'secure_profile_drift')
    for prop, expected in (('User', 'mimirelation'), ('Group', 'mimirelation'), ('WorkingDirectory', str(H.REPO))):
        H.require(H.run(['systemctl', 'show', '--property=' + prop, '--value', H.UNIT], 'service_identity').strip() == expected, 'service_identity_drift')
    H.require(H.run([H.PB, '--version'], 'pocketbase_version').strip() == 'pocketbase version 0.38.1', 'pocketbase_version_drift')
    environment = H.run(['systemctl', 'show', '--property=Environment', '--value', H.UNIT], 'environment_metadata')
    private_config = Path('/etc/mimirelation/security.env').read_text()
    for flag in ('MIMIRELATION_ACTIONS', 'VITE_MIMIRELATION_ACTIONS'):
        H.require(flag + '=1' not in environment and flag + '=1' not in private_config, 'actions_must_remain_disabled')


def installed_sources():
    expected = {Path(name).name: digest for name, digest in H.SOURCE.items()
                if str(Path(name).parent) in ('pb_migrations', 'security/pb_migrations')}
    expected[H.PROVISION] = H.PROVISION_SHA256
    H.no_symlink(H.OLD_MIGRATIONS)
    H.require({p.name for p in H.OLD_MIGRATIONS.iterdir()} == set(expected), 'installed_security_migration_inventory_drift')
    for name, digest in expected.items():
        p = H.OLD_MIGRATIONS / name
        H.no_symlink(p)
        H.require(p.is_file() and hashlib.sha256(p.read_bytes()).hexdigest() == digest, 'installed_security_migration_drift')
    hooks = H.REPO / 'pb_hooks'
    H.no_symlink(hooks)
    H.require(not hooks.exists() or (hooks.is_dir() and not any(hooks.iterdir())), 'unexpected_legacy_hooks')
    entries = dict(line.split('=', 1) for line in Path('/etc/mimirelation/security.env').read_text().splitlines() if '=' in line and not line.startswith('#'))
    H.require(not entries.get('POCKETBASE_HOOKS_DIR'), 'unexpected_legacy_hook_configuration')


def preflight(login):
    H.require(platform.system() == 'Linux' and platform.machine() == 'x86_64', 'wrong_architecture')
    H.preflight(login)
    config_proof()
    installed_sources()
    observed = version(INSTALL)
    H.require(re.fullmatch(r'v22\.\d+\.\d+', observed), 'unexpected_previous_major')
    H.require(tuple(map(int, observed[1:].split('.'))) < tuple(map(int, VERSION.split('.'))), 'upgrade_not_needed_no_replay')
    for p in (PREVIOUS, STAGED):
        H.no_symlink(p)
        H.require(not p.exists(), 'node_destination_exists_no_replay')
    H.no_symlink(INSTALL.parent)
    info = INSTALL.parent.stat()
    H.require(info.st_uid == 0 and info.st_mode & 0o022 == 0, 'unsafe_install_parent')
    tree_proof(INSTALL)
    return observed


def safe_members(archive):
    members = archive.getmembers()
    H.require(len(members) < 100_000 and sum(max(0, m.size) for m in members) < 1024**3, 'archive_too_large')
    names = set()
    for m in members:
        name = posixpath.normpath(m.name)
        H.require(not m.name.startswith('/') and name == m.name.rstrip('/') and (name == TOP or name.startswith(TOP + '/')) and name not in names, 'unsafe_archive_path')
        names.add(name)
        H.require(m.isfile() or m.isdir() or m.issym(), 'unsafe_archive_type')
        H.require(m.issym() or not m.mode & 0o7022, 'unsafe_archive_permissions')
        if m.issym():
            target = posixpath.normpath(posixpath.join(posixpath.dirname(name), m.linkname))
            H.require(not m.linkname.startswith('/') and target.startswith(TOP + '/'), 'archive_link_escape')
    # No member may be extracted through another member's symlink ancestor.
    links = {posixpath.normpath(m.name) for m in members if m.issym()}
    H.require(not any(str(parent) in links for m in members for parent in Path(m.name).parents), 'archive_symlink_parent')
    return members


def stage():
    archive_path = WORK / 'node.tar.xz'
    class NoRedirect(urllib.request.HTTPRedirectHandler):
        def redirect_request(self, *args, **kwargs):
            return None
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())
    digest = hashlib.sha256()
    total = 0
    deadline = time.monotonic() + 180
    with opener.open(URL, timeout=30) as response, archive_path.open('xb') as output:
        H.require(response.status == 200 and response.geturl() == URL, 'unexpected_download_origin')
        while True:
            chunk = response.read(1024 * 1024)
            if not chunk:
                break
            total += len(chunk)
            H.require(total <= 128 * 1024**2 and time.monotonic() < deadline, 'archive_download_limit')
            digest.update(chunk)
            output.write(chunk)
        output.flush()
        os.fsync(output.fileno())
    H.require(digest.hexdigest() == ARCHIVE_SHA, 'node_archive_checksum_mismatch')
    extraction = WORK / 'distribution'
    extraction.mkdir(mode=0o700)
    with tarfile.open(archive_path, 'r:xz') as archive:
        archive.extractall(extraction, members=safe_members(archive), filter='data')
    extracted = extraction / TOP
    tree_proof(extracted)
    H.require(version(extracted) == 'v' + VERSION, 'staged_node_version_mismatch')
    # No writers stopped yet. Stage onto the installation filesystem before cutover.
    H.require(not STAGED.exists(), 'node_destination_race')
    extracted.rename(STAGED)
    H.require(version(STAGED) == 'v' + VERSION, 'staged_node_version_mismatch')
    npm_version = H.run(['/usr/bin/env', '-i', 'HOME=/srv/mimirelation', 'PATH=' + str(STAGED / 'bin') + ':/usr/bin:/bin', str(STAGED / 'bin/npm'), '--version'], 'staged_npm_version').strip()
    H.require(re.fullmatch(r'\d+\.\d+\.\d+', npm_version), 'npm_version_invalid')
    return tree_proof(STAGED)


def internal_checks(login, captured):
    end = time.monotonic() + 120
    while True:
        try:
            if all(H.request('/api/health', port=p)[0] == 200 for p in (8170, 8190, 5173)):
                break
        except (OSError, ValueError):
            pass
        H.require(time.monotonic() < end, 'runtime_health_timeout')
        time.sleep(1)
    headers = {'Host': H.HOST, 'Tailscale-User-Login': login, 'x-mimirelation-client': '1'}
    H.require(H.request('/api/identity', headers)[0] == 200, 'owner_bootstrap_failed')
    H.require(H.request('/api/identity', {'Host': H.HOST, 'x-mimirelation-client': '1'})[0] == 401, 'missing_identity_not_denied')
    H.require(H.request('/api/relations/proposal-list', headers, {})[0] == 404, 'actions_not_disabled')
    H.run([H.NODE, str(captured / 'scripts/check-vite-module-graph.mjs'), '--base=http://127.0.0.1:5173', '--host=' + H.HOST, '--minimum=20', '--concurrency=4'], 'vite_module_graph')
    return {'health': True, 'ownerIdentity': True, 'missingIdentityDenied': True, 'actionsDisabled': True, 'moduleGraph': True}


def activate(login):
    observed = preflight(login)
    H.prepare_work()
    doc = {'status': 'preparing', 'target': 'jasmine', 'ctid': 157, 'previousVersion': observed, 'targetVersion': 'v' + VERSION, 'snapshotValidated': False, 'applicationStopIssued': False}
    H.receipt(doc)
    try:
        old_distribution = tree_proof(INSTALL)
        secure_config = config_proof()
        new_distribution = stage()
        H.new_file(WORK / 'integrity.json', json.dumps({'previous': old_distribution, 'installed': new_distribution, 'config': secure_config}))
        H.verify_source()
        H.ctl('stop', H.TIMER)
        H.require(H.state(H.TIMER) == 'inactive', 'timer_not_stopped')
        H.require(H.state(H.BACKUP) == 'inactive', 'backup_race_before_writer_stop')
        doc['applicationStopIssued'] = True
        H.receipt(doc)
        H.ctl('stop', H.UNIT)
        H.require(H.state(H.UNIT) == 'inactive', 'application_not_stopped')
        H.no_writer()
        before = H.fingerprints()
        captured = H.capture()
        env = dict(os.environ, POCKETBASE_BINARY=H.PB, TMPDIR=str(WORK), COPYFILE_DISABLE='1')
        archive = WORK / 'before-node.tar.gz'
        report = json.loads(H.run([H.NODE, str(captured / 'scripts/snapshot-pocketbase.mjs'), '--source', str(H.DATA), '--output', str(archive), '--runtime-metadata', '/var/lib/mimirelation/runtime/pocketbase.json', '--confirm-stopped'], 'snapshot', env=env))
        validation = json.loads(H.run([H.NODE, str(captured / 'scripts/validate-pocketbase-snapshot.mjs'), '--archive', str(archive)], 'isolated_restore', env=env))
        H.require(report.get('ok') and validation.get('ok') and report['sha256'] == validation['sha256'], 'snapshot_or_restore_invalid')
        doc.update(status='snapshot_validated', snapshotValidated=True, archiveSha256=report['sha256'])
        H.receipt(doc)
        H.no_writer()
        H.require(tree_proof(INSTALL) == old_distribution and tree_proof(STAGED) == new_distribution and config_proof() == secure_config, 'pre_swap_drift')
        H.require(not PREVIOUS.exists(), 'previous_destination_race')
        doc['status'] = 'swap_attempting'
        H.receipt(doc)
        INSTALL.rename(PREVIOUS)
        STAGED.rename(INSTALL)
        directory_fd = os.open(INSTALL.parent, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(directory_fd)
        finally:
            os.close(directory_fd)
        H.require(tree_proof(PREVIOUS) == old_distribution and tree_proof(INSTALL) == new_distribution and version(INSTALL) == 'v' + VERSION, 'installed_node_unverified')
        H.require(H.fingerprints() == before and config_proof() == secure_config, 'pre_start_data_or_configuration_drift')
        H.verify_source()
        installed_sources()
        H.chown_tree(H.DATA, H.pwd.getpwnam('mimirelation'))
        doc['status'] = 'node_installed'
        H.receipt(doc)
        H.ctl('start', H.UNIT)
        profile()
        doc.update(status='node_started_pending_browser', internalChecks=internal_checks(login, captured))
        H.receipt(doc)
        return doc
    except Exception as error:
        code = error.args[0] if isinstance(error, H.Refused) else 'node_upgrade_failed'
        if doc['applicationStopIssued']:
            proof = H.contain()
            doc.update(status='failed_held_closed' if proof['verifiedClosed'] else 'containment_unverified', containment=proof, error=code)
        else:
            try:
                H.ctl('start', H.TIMER)
                H.require(H.state(H.TIMER) == 'active', 'timer_not_restored')
                doc.update(status='refused_before_writer_stop', error=code)
            except Exception:
                doc.update(status='timer_restore_unverified', error=code)
        H.receipt(doc)
        return doc


def main(payload):
    os.umask(0o077)
    initialize(payload)
    H.require(os.geteuid() == 0 and socket.gethostname() == 'jasmine', 'wrong_target')
    H.require(set(payload) <= {'phase', 'helper', 'sourceManifest', 'ownerLogin', 'browserPostflightPassed'}, 'unexpected_payload')
    phase = payload.get('phase')
    H.require(phase in ('preflight', 'status', 'activate', 'finish'), 'invalid_phase')
    if phase == 'status':
        return H.read_receipt() if WORK.exists() else {'status': 'not_started', 'target': 'jasmine', 'ctid': 157}
    login = payload.get('ownerLogin', '')
    H.require(isinstance(login, str) and re.fullmatch(r'[A-Za-z0-9._+@-]{1,255}', login) and '@' in login, 'invalid_verified_owner')
    if phase == 'preflight':
        return {'status': 'preflight_ready', 'target': 'jasmine', 'ctid': 157, 'previousVersion': preflight(login), 'targetVersion': 'v' + VERSION}
    H.no_symlink(LOCK)
    with LOCK.open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if phase == 'activate':
            return activate(login)
        doc = H.read_receipt()
        H.require(doc['status'] == 'node_started_pending_browser' and doc['snapshotValidated'] and payload.get('browserPostflightPassed') is True, 'finish_requires_browser_postflight')
        profile()
        H.verify_source()
        installed_sources()
        integrity_path = WORK / 'integrity.json'
        H.no_symlink(integrity_path)
        integrity = json.loads(integrity_path.read_text())
        H.require(integrity == {'previous': tree_proof(PREVIOUS), 'installed': tree_proof(INSTALL), 'config': config_proof()}, 'finish_integrity_drift')
        H.require(version(INSTALL) == 'v' + VERSION and H.state(H.BACKUP) == 'inactive' and not H.STAGE.exists() and not H.ENV_FILE.exists() and not H.DROPIN.exists(), 'finish_runtime_drift')
        H.ctl('start', H.TIMER)
        H.require(H.state(H.TIMER) == 'active', 'backup_timer_resume_unverified')
        doc['status'] = 'complete'
        H.receipt(doc)
        return doc


if __name__ == '__main__':
    try:
        print(json.dumps(main(globals().get('APPROVED_PAYLOAD', {}))))
    except Exception as error:
        safe_error = error.args[0] if H and isinstance(error, H.Refused) else 'node_job_refused_or_locked'
        print(json.dumps({'status': 'refused', 'target': 'jasmine', 'ctid': 157, 'error': safe_error}))
