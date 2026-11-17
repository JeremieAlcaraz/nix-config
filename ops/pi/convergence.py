"""Module Pi du protocole observé. Transport sans artefact jusqu'au besoin prouvé.

Chargé avec les sources épinglées de convergence.py et remote.py. Les opérations
restent celles de l'installateur Pi ; ni session ni credential n'est inspecté.
"""
from __future__ import annotations

import contextlib
import io
import json
import os
from pathlib import Path
import re
import signal
import socket
import sys
import tarfile
import tempfile
import uuid

import infra_convergence as protocol
import infra_pi_remote as pi

MAX_BUNDLE = 128 * 1024 * 1024
# Durée maximale pendant laquelle la cible attend le contrôleur en détenant les verrous.
CONTROLLER_TIMEOUT = 900


def stamp(path):
    try:
        st = path.lstat()
        return {k: getattr(st, 'st_' + k) for k in ('ino', 'mode', 'uid', 'gid', 'size', 'mtime_ns')}
    except FileNotFoundError:
        return None


def ownership(path):
    """Preuve stable d'un profil vivant : Pi réécrit settings.json et son dossier."""
    try:
        st = path.lstat()
        return {'uid': st.st_uid, 'gid': st.st_gid, 'mode': st.st_mode}
    except FileNotFoundError:
        return None


def exists(path):
    # Path.exists() peut masquer une erreur de permission selon la version Python.
    return stamp(path) is not None


def inspect(host, manifest, p, health=True):
    """Lecture seule. Les settings ne sortent jamais du processus, même sous forme de hash."""
    protocol.require(re.fullmatch(r'[a-zA-Z0-9][a-zA-Z0-9.-]{0,200}', manifest['release_id']), 'invalid-release-id')
    release = p['releases'] / manifest['release_id']
    items = []

    def item(name, state, observed, action='configure', requires=(), effects=()):
        value = {'id': host + '/pi/' + name, 'state': state, 'observed': observed,
                 'action': action, 'requires': [host + '/pi/' + n for n in requires], 'effects': list(effects)}
        items.append(value)
        return value

    def safe_release(path, expected=None):
        protocol.require(not p['home'].is_symlink() and not p['releases'].is_symlink(), 'release-parent-symlink')
        protocol.require(not path.is_symlink() and not (path / 'receipt.json').is_symlink(), 'release-symlink')
        return pi.verify_release(path, expected)

    state, proof = 'unknown', {'code': 'prerequisites-unavailable'}
    try:
        os_release = (p['root'] / 'etc/os-release').read_text()
        os_id = next((line.split('=', 1)[1].strip().strip('"') for line in os_release.splitlines() if line.startswith('ID=')), '')
        arch = pi.ARCH.get(pi.platform.machine(), 'unsupported')
        supported = pi.platform.system() == 'Linux' and os_id in ('debian', 'ubuntu') and arch in manifest['node']['sha256'] and sys.version_info >= (3, 9)
        state = 'conform' if supported else 'conflict'
        proof = {'os': os_id if os_id in ('debian', 'ubuntu') else 'unsupported',
                 'architecture': arch, 'python': '.'.join(map(str, sys.version_info[:3]))}
    except OSError:
        pass
    item('prerequisites', state, proof)
    health = health and state == 'conform'

    state, proof = 'absent', {'release_id': manifest['release_id']}
    try:
        protocol.require(not p['home'].is_symlink() and not p['releases'].is_symlink(), 'release-parent-symlink')
        if exists(p['releases'] / ('.stage-' + manifest['release_id'])):
            state, proof = 'conflict', {'code': 'partial-staging'}
        elif exists(release):
            receipt = safe_release(release, manifest['release_id'])
            protocol.require(all(receipt[k] == manifest[k] for k in ('pi', 'agents_rev', 'base_build_sha256')), 'receipt-pin-mismatch')
            protocol.require(receipt['node'] == manifest['node']['version'], 'node-pin-mismatch')
            protocol.require(pi.sha256(release / 'base/build.json') == manifest['base_build_sha256'], 'base-pin-mismatch')
            protocol.require(pi.cli(release).relative_to(release).as_posix() == manifest['cli_path'], 'cli-pin-mismatch')
            pi.verify_base(release / 'base', prepared=True)
            protocol.require(not health or not pi.smoke(p, release, manifest), 'release-health-failed')
            state, proof = 'conform', {'release_id': receipt['release_id'], 'tree_sha256': receipt['tree_sha256'],
                                       'receipt': stamp(release / 'receipt.json'), 'health': 'verified' if health else 'not-run'}
    except OSError:
        state, proof = 'unknown', {'code': 'release-observation-failed'}
    except (pi.Refused, protocol.Refused, ValueError, KeyError):
        state, proof = 'conflict', {'code': 'release-integrity-or-health'}
    item('release', state, proof, 'install', requires=('prerequisites',), effects=('prepare-pinned-release',))

    state, proof = 'absent', {'current': stamp(p['current']), 'previous': stamp(p['previous'])}
    try:
        for name in ('current', 'previous'):
            link = p[name]
            if link.is_symlink():
                target = os.readlink(link)
                protocol.require(re.fullmatch(r'releases/[a-zA-Z0-9][a-zA-Z0-9.-]{0,200}', target), 'invalid-release-link')
                receipt = safe_release(p['home'] / target)
                proof[name + '_release'] = receipt['tree_sha256']
            else:
                protocol.require(not exists(link), 'foreign-release-path')
        if p['current'].is_symlink():
            state = 'conform' if os.readlink(p['current']) == 'releases/' + manifest['release_id'] else 'version-different'
    except OSError:
        state, proof = 'unknown', {'code': 'release-link-observation-failed'}
    except (pi.Refused, protocol.Refused, ValueError, KeyError):
        state, proof = 'conflict', {'code': 'invalid-current-or-previous'}
    item('current', state, proof, requires=('release',), effects=('switch-current-keep-previous',))

    state, proof = 'absent', {'file': stamp(p['wrapper'])}
    try:
        pi.guard_wrapper(p)
        if exists(p['wrapper']):
            expected = f'#!/bin/sh\n{pi.MARKER}\nexec {p["current"]}/node/bin/node {p["current"]}/{manifest["cli_path"]} "$@"\n'
            state = 'conform' if p['wrapper'].read_text() == expected and p['wrapper'].stat().st_mode & 0o7777 == 0o755 else 'configuration-different'
    except OSError:
        state, proof = 'unknown', {'code': 'wrapper-observation-failed'}
    except (pi.Refused, UnicodeError):
        state, proof = 'conflict', {'code': 'foreign-wrapper'}
    item('wrapper', state, proof, requires=('current',), effects=('configure-managed-wrapper',))

    for account in manifest['accounts']:
        protocol.require(re.fullmatch(r'[a-z][a-z0-9-]{0,62}', account['user']), 'invalid-account')
        name = 'account-' + account['user']
        state, proof = 'unknown', {'code': 'account-unavailable'}
        try:
            user, agent = pi.account_paths(account, p['root'])
            settings = agent / 'settings.json'
            protocol.require('..' not in agent.parts, 'noncanonical-agent-directory')
            protocol.require(not agent.parent.is_symlink() and not agent.is_symlink() and not settings.is_symlink(), 'account-symlink')
            protocol.require(not exists(agent) or agent.is_dir() and agent.stat().st_uid == user.pw_uid, 'foreign-agent-directory')
            protocol.require(not exists(settings) or settings.stat().st_uid == user.pw_uid, 'foreign-settings-owner')
            protocol.require(not exists(settings) or settings.stat().st_size <= 1048576, 'settings-too-large')
            protocol.require(all(not exists(d) or d.stat().st_mode & 0o500 == 0o500 for d in (agent.parent, agent)), 'unreadable-agent-directory')
            protocol.require(not exists(settings) or settings.stat().st_mode & 0o400, 'unreadable-settings')
            data = json.loads(settings.read_text()) if exists(settings) else {}
            protocol.require(isinstance(data, dict) and isinstance(data.get('packages', []), list), 'invalid-settings')
            configured = p['entry'] in data.get('packages', [])
            state = 'conform' if configured else ('configuration-different' if exists(settings) else 'absent')
            proof = {'directory': ownership(agent), 'settings': ownership(settings), 'base_configured': configured}
            if configured and health and items[0]['state'] == 'conform':
                protocol.require(not pi.smoke(p, release, manifest, account['user']), 'account-health-failed')
        except KeyError:
            pass  # compte système absent : observation impossible, pas création implicite
        except OSError:
            state, proof = 'unknown', {'code': 'account-observation-failed'}
        except (protocol.Refused, pi.Refused, ValueError):
            state, proof = 'conflict', {'code': 'account-configuration-or-health'}
        item(name, state, proof, requires=('wrapper',), effects=('add-base-preserve-other-settings',))
    return items


def observed_plan(host, manifest, p, source_sha256, health=True):
    journal = protocol.Journal(p['state'])
    return protocol.plan(host, manifest, inspect(host, manifest, p, health), source_sha256, journal.head())


def apply_operations(plan, manifest, p, bundle=None, stage_manifest=None):
    """L'appelant détient les verrous host puis Pi ; jamais de verrou imbriqué."""
    protocol.require(not plan['blocked'], 'blocked-plan')
    journal, run = protocol.Journal(p['state']), uuid.uuid4().hex
    completed = []
    if not plan['operations']:
        if plan['requires_reconciliation']:
            journal.record(run, 'reconciled', plan['sha256'])
        return protocol.result(plan, 'unchanged')
    for operation in plan['operations']:
        key = operation['id'].split('/')[-1]
        journal.record(run, 'started', plan['sha256'], operation['id'])
        try:
            with contextlib.redirect_stdout(io.StringIO()):
                if key == 'release':
                    protocol.require(bundle is not None, 'bundle-required')
                    pi.stage(p, bundle, stage_manifest or manifest)
                elif key == 'current':
                    pi.switch(p, manifest['release_id'])
                elif key == 'wrapper':
                    pi.ensure_wrapper(p, p['releases'] / manifest['release_id'])
                elif key.startswith('account-'):
                    account = next(a for a in manifest['accounts'] if 'account-' + a['user'] == key)
                    pi.configure_account(p, account, p['root'])
                else:
                    raise protocol.Refused('unsupported-resource')
            check = next(r for r in inspect(plan['host'], manifest, p, health=False) if r['id'] == operation['id'])
            protocol.require(check['state'] == 'conform', 'resource-verification-failed')
            completed.append(operation['id'])
            journal.record(run, 'confirmed', plan['sha256'], operation['id'])
        except BaseException:
            # "started" reste durable : pas de réexécution sans nouveau plan observé.
            return protocol.result(plan, 'partial' if completed else 'unknown', len(completed), completed, 'operation-unconfirmed')
    if any(r['state'] != 'conform' for r in inspect(plan['host'], manifest, p)):
        return protocol.result(plan, 'partial', len(completed), completed, 'final-verification-failed')
    journal.record(run, 'finished', plan['sha256'])
    return protocol.result(plan, 'changed', len(completed), completed)


def emit(value):
    print(json.dumps(value, sort_keys=True), flush=True)


@contextlib.contextmanager
def deadline(seconds):
    """Un contrôleur gelé ne garde pas les verrous : TimeoutError avant toute écriture."""
    def expired(*_):
        raise TimeoutError('controller-timeout')
    previous = signal.signal(signal.SIGALRM, expired)
    signal.alarm(seconds)
    try:
        yield
    finally:
        signal.alarm(0)
        signal.signal(signal.SIGALRM, previous)


def serve():
    """Une session SSH : observation, verrou, éventuel bundle, relecture puis application."""
    request = json.loads(sys.stdin.buffer.readline(1048576))
    protocol.require(request['host'] == socket.gethostname().split('.')[0], 'target-identity-mismatch')
    protocol.require(request['phase'] in ('plan', 'apply'), 'invalid-phase')
    p, manifest = pi.paths(), request['manifest']
    if request['phase'] == 'plan':
        emit({'event': 'plan', 'plan': observed_plan(request['host'], manifest, p, request['source_sha256'])})
        return
    with pi.locked(p):
        plan = observed_plan(request['host'], manifest, p, request['source_sha256'])
        expected = request.get('expected_sha256')
        protocol.require(not plan['blocked'], 'blocked-plan')
        protocol.require(not expected or expected == plan['sha256'], 'stale-observed-plan')
        protocol.require(expected or not plan['requires_reconciliation'], 'reconciliation-required')
        needs_bundle = any(o['action'] == 'install' for o in plan['operations'])
        emit({'event': 'ready', 'plan': plan, 'needs_bundle': needs_bundle})
        with deadline(CONTROLLER_TIMEOUT):
            message = json.loads(sys.stdin.buffer.readline(4096) or b'{}')
            protocol.require(message.get('action') == 'continue', 'controller-cancelled')
            size = message.get('bytes', 0)
            protocol.require(isinstance(size, int) and 0 <= size <= MAX_BUNDLE and bool(size) == needs_bundle, 'invalid-bundle-size')
            data = sys.stdin.buffer.read(size) if size else b''
        with tempfile.TemporaryDirectory(prefix='infra-pi-converge-') as tmp:
            bundle = Path(tmp)
            stage_manifest = manifest
            if size:
                protocol.require(len(data) == size, 'incomplete-bundle')
                with tarfile.open(fileobj=io.BytesIO(data)) as archive:
                    pi.safe_extract(archive, bundle)
                stage_manifest = json.loads((bundle / 'manifest.json').read_text())
                protocol.require({k: v for k, v in stage_manifest.items() if k != 'build_py_sha256'} == manifest, 'bundle-manifest-mismatch')
            fresh = observed_plan(request['host'], manifest, p, request['source_sha256'])
            protocol.require(fresh['sha256'] == plan['sha256'], 'state-changed-before-write')
            emit({'event': 'result', 'result': apply_operations(plan, manifest, p, bundle if size else None, stage_manifest)})


def main():
    try:
        protocol.require(os.geteuid() == 0, 'root-required')
        protocol.require(pi.platform.system() == 'Linux' and sys.version_info >= (3, 9), 'linux-python39-required')
        serve()
    except (protocol.Refused, pi.Refused, OSError, ValueError, KeyError, tarfile.TarError) as exc:
        # Jamais d'exception brute : elle peut contenir des settings ou la sortie d'un outil.
        # Seuls les codes littéraux du protocole et le délai contrôleur sont transmis.
        error = {'event': 'error', 'code': 'convergence-refused-read-status-before-retry'}
        reason = str(exc) if isinstance(exc, (protocol.Refused, TimeoutError)) else ''
        if re.fullmatch(r'[a-z][a-z0-9-]{1,63}', reason):
            error['reason'] = reason
        emit(error)
        return 2
    return 0
