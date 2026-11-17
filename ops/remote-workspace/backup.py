#!/usr/bin/env python3
"""Snapshot Restic et restauration probante dans un répertoire neuf.

Aucun init/prune/forget automatique, aucune restauration sur le workspace vivant.
Les profils Hermes natifs restent sous leur contrat de backup propre (#885).
"""
import fnmatch
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import stat
import uuid
import fcntl
from workspace import Target, require, run
from access import private_file
import convergence as cv

EXCLUDED = ('node_modules', '.venv', 'venv', '__pycache__', 'dist', 'build', '.next',
            'target', '.gradle', '.cache', 'secrets', '.ssh', '.env*', '*.pem', '*.key',
            'credentials', 'credentials.*', 'auth.json', 'tea', '.git-credentials', '*.socket', '*.sock',
            '.npmrc', '.pypirc', '.netrc', '*.p12', '*.pfx')


def excluded(parts):
    # Une branche nommée build/target n'est pas un artefact : conserver .git.
    if '.git' in parts:
        return False
    return any(fnmatch.fnmatchcase(part, pattern) for part in parts for pattern in EXCLUDED)


def manifest(root):
    result = {}
    def walk(directory):
        for p in sorted(directory.iterdir()):
            relative = p.relative_to(root)
            if excluded(relative.parts) or relative == Path('manifest.json'):
                continue
            s = p.lstat()
            require(not ('.git' in relative.parts and stat.S_ISLNK(s.st_mode)), 'backup-git-symlink-unsupported')
            require(relative.parts[-4:] != ('.git', 'objects', 'info', 'alternates'), 'backup-git-alternates-unsupported')
            if stat.S_ISLNK(s.st_mode):
                result[str(relative)] = {'link': os.readlink(p)}
            elif stat.S_ISDIR(s.st_mode):
                result[str(relative)] = {'directory': True, 'mode': stat.S_IMODE(s.st_mode)}
                walk(p)
            elif stat.S_ISREG(s.st_mode):
                digest = hashlib.sha256()
                with p.open('rb') as handle:
                    for block in iter(lambda: handle.read(1024 * 1024), b''):
                        digest.update(block)
                result[str(relative)] = {'sha256': digest.hexdigest(), 'mode': stat.S_IMODE(s.st_mode)}
            else:
                raise cv.Refused('backup-special-file')
    walk(root)
    return result


def environment(p):
    cfg = p['backup']
    private_file(cfg['password_file'])
    repo = Target().check_chain(cfg['repository'])
    require(repo.is_dir() and (repo / 'config').is_file() and not (repo / 'config').is_symlink(), 'restic-repository-not-prepared')
    require(all(f.stat().st_uid == os.geteuid() and not (f.stat().st_mode & 0o022) for f in (repo, repo / 'config')), 'restic-repository-foreign')
    return {'RESTIC_REPOSITORY': str(repo), 'RESTIC_PASSWORD_FILE': cfg['password_file']}


def backup_state(p):
    state = Target().check_chain(p['backup']['state'])
    require(state.is_dir() and state.stat().st_uid == os.geteuid() and stat.S_IMODE(state.stat().st_mode) == 0o700, 'backup-state-not-prepared')
    return state


def sources(p):
    # checkout + variantes ; les sessions/profils Pi explicitement prévus par #880.
    values = p['backup']['workspace_sources'][:]
    values += [p['workspace']['checkout'] + '.' + v for v in p['variants']]
    # Aucun doublon imbriqué ; aucune traversée des liens vers d'autres profils.
    values = sorted(set(values))
    require(all(not Path(a).is_relative_to(Path(b)) for a in values for b in values if a != b), 'backup-sources-overlap')
    return values


def snapshot_info(p, ident, env=None):
    # Restic 0.14 émet un ID court dans summary ; résoudre ce préfixe, sans
    # lancer un nouveau backup ni assimiler un préfixe ambigu à une preuve.
    require(isinstance(ident, str) and re.fullmatch(r'[a-f0-9]{8,64}', ident), 'snapshot-unconfirmed')
    rows = json.loads(run(['restic', '--no-cache', 'snapshots', '--json', ident],
                          env=environment(p) if env is None else env, timeout=60))
    require(len(rows) == 1, 'snapshot-prefix-ambiguous')
    info = rows[0]
    require(re.fullmatch(r'[a-f0-9]{64}', info['id']) and info['id'].startswith(ident), 'snapshot-id-mismatch')
    require(info['hostname'] == p['host'] and 'infra-workspace:' + p['project'] in info.get('tags', []), 'snapshot-identity-mismatch')
    return info


def copy_source(source, destination):
    before = manifest(source)
    def ignore(directory, names):
        relative = Path(directory).relative_to(source)
        return [name for name in names if excluded((*relative.parts, name))]
    shutil.copytree(source, destination, symlinks=True, ignore=ignore)
    require(manifest(destination) == before == manifest(source), 'backup-source-changing')


def snapshot(p):
    target = Target()
    env = environment(p)
    state = backup_state(p)
    lock = target.check_chain(str(state / '.lock'))
    with lock.open('a') as handle:
        fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
        require(not list(state.glob('staging-*')), 'backup-staging-needs-reconciliation')
        stage = state / ('staging-' + uuid.uuid4().hex)
        stage.mkdir(mode=0o700)
        # Les copies restent privées ; les filtres conservent le chemin relatif
        # complet, notamment .git/refs/heads/build. Aucun symlink n'est suivi.
        try:
            for i, value in enumerate(sources(p)):
                source = target.check_chain(value)
                require(source.is_dir(), 'backup-source-absent')
                copy_source(source, stage / str(i))
            proof = {'host': p['host'], 'project': p['project'], 'sources': sources(p), 'entries': manifest(stage)}
            (stage / 'manifest.json').write_text(json.dumps(proof, sort_keys=True) + '\n')
            (stage / 'manifest.json').chmod(0o600)
            raw = run(['restic', '--no-cache', 'backup', '--json', '--tag', 'infra-workspace:' + p['project'], '.'], env=env, cwd=stage, timeout=600)
            summaries = [json.loads(line) for line in raw.splitlines() if json.loads(line).get('message_type') == 'summary']
            require(len(summaries) == 1, 'snapshot-unconfirmed')
            info = snapshot_info(p, summaries[0]['snapshot_id'], env)
            require(info['paths'] == [str(stage)], 'snapshot-source-mismatch')
            ident = info['id']
            # Conserver une preuve hors Git ; aucune donnée de session dans stdout.
            receipt = {'snapshot': ident, 'project': p['project'], 'manifest_sha256': hashlib.sha256((stage / 'manifest.json').read_bytes()).hexdigest()}
            output = state / ('snapshot-' + ident + '.json')
            require(not output.exists(), 'snapshot-receipt-exists')
            output.write_text(json.dumps(receipt) + '\n'); output.chmod(0o600)
            shutil.rmtree(stage)
            return receipt
        except cv.Refused:
            raise
        except Exception:
            # Une copie interrompue reste visible ; jamais de suppression/rejeu implicite.
            raise cv.Refused('backup-failed-inspect-private-state') from None


def reconcile_snapshot(p, ident):
    """Commande explicite après une confirmation interrompue ; jamais de backup rejoué."""
    state = backup_state(p)
    lock = Target().check_chain(str(state / '.lock'))
    with lock.open('a') as handle:
        fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
        return _reconcile_snapshot(p, ident)


def _reconcile_snapshot(p, ident):
    require(isinstance(ident, str) and re.fullmatch(r'[a-f0-9]{64}', ident), 'full-snapshot-id-required')
    target = Target(); state = backup_state(p)
    info = snapshot_info(p, ident)
    require(len(info['paths']) == 1, 'snapshot-source-mismatch')
    stage = target.check_chain(info['paths'][0])
    require(stage.parent == state and stage.name.startswith('staging-') and stage.is_dir(), 'snapshot-stage-mismatch')
    proof_file = stage / 'manifest.json'
    proof = json.loads(private_file(str(proof_file)))
    require(proof['host'] == p['host'] and proof['project'] == p['project'] and proof['sources'] == sources(p), 'snapshot-proof-mismatch')
    require(proof['entries'] == manifest(stage), 'snapshot-stage-changed')
    receipt = state / ('snapshot-' + ident + '.json')
    expected = {'snapshot': ident, 'project': p['project'], 'manifest_sha256': hashlib.sha256(proof_file.read_bytes()).hexdigest()}
    if receipt.exists():
        require(json.loads(private_file(str(receipt))) == expected, 'snapshot-receipt-mismatch')
    else:
        fd = os.open(receipt, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, 'w') as handle:
            handle.write(json.dumps(expected) + '\n')
    restored = restore_check(p, ident)
    # Le staging n'est retiré qu'après cette demande explicite et la preuve Restic.
    shutil.rmtree(stage)
    return {'receipt': expected, 'restore': restored, 'backup_replayed': False}


def restore_check(p, ident):
    require(re.fullmatch(r'[a-f0-9]{64}', ident), 'invalid-snapshot-id')
    target = Target(); env = environment(p)
    state = backup_state(p)
    record = json.loads(private_file(str(state / ('snapshot-' + ident + '.json'))))
    require(record['snapshot'] == ident and record['project'] == p['project'], 'snapshot-receipt-mismatch')
    destination = state / ('restore-check-' + uuid.uuid4().hex)
    destination.mkdir(mode=0o700)
    run(['restic', '--no-cache', 'restore', ident, '--target', str(destination)], env=env, timeout=600)
    proof_file = destination / 'manifest.json'
    require(proof_file.is_file() and not proof_file.is_symlink(), 'restore-proof-missing')
    require(hashlib.sha256(proof_file.read_bytes()).hexdigest() == record['manifest_sha256'], 'restore-proof-mismatch')
    proof = json.loads(proof_file.read_text())
    require(proof['host'] == p['host'] and proof['project'] == p['project'] and proof['sources'] == sources(p), 'restore-identity-mismatch')
    require(manifest(destination) == proof['entries'], 'restore-bytes-or-links-mismatch')
    # Vérification Git hors hooks, sans toucher aux originaux.
    for i, value in enumerate(proof['sources']):
        if value == p['workspace']['checkout'] or value.startswith(p['workspace']['checkout'] + '.'):
            run(['git', '-c', 'safe.directory=' + str(destination / str(i)), '-c', 'core.fsmonitor=false',
                 '-C', str(destination / str(i)), 'fsck', '--no-reflogs'], timeout=120)
    return {'snapshot': ident, 'restore': str(destination), 'verified': True,
            'files_and_links': len(proof['entries']), 'workspace_overwritten': False,
            'hermes_native_state': 'separate-contract', 'restored_credentials': False, 'content_secret_audit': 'not-performed'}
