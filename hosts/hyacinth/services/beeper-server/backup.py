#!/usr/bin/env python3
"""Snapshot Beeper chiffré et restauration isolée ; aucun démarrage d’une copie."""
import argparse
from contextlib import closing
import hashlib
import json
import os
from pathlib import Path
import shutil
import sqlite3
import stat
import subprocess
import tempfile

SOURCE = Path('/var/lib/hermes-integrations/beeper/.beeper')
STAGE = Path('/var/lib/hyacinth-backup/beeper-server')
PRIVATE = Path('/var/lib/hyacinth-backup')
ENV = {'RESTIC_REPOSITORY': 'rclone:gdrive_crocus:hyacinth-hermes-runtime',
       'RESTIC_PASSWORD_FILE': '/root/.config/restic/hyacinth-hermes-runtime-password',
       'RCLONE_CONFIG': '/root/.config/rclone/rclone.conf'}
ALLOWED = ('config.json', 'installations.json', 'targets', 'profiles')


def require(ok):
    if not ok:
        raise ValueError('backup-contract-refused')


def sha(path):
    value = hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            value.update(chunk)
    return value.hexdigest()


def check(staging):
    require(staging.is_dir() and not staging.is_symlink())
    manifest = json.loads((staging / 'manifest.json').read_text())
    require(manifest.get('format') == 1 and manifest.get('files'))
    databases = 0
    for record in manifest['files']:
        rel = Path(record['path'])
        require(not rel.is_absolute() and '..' not in rel.parts)
        p = staging / rel
        require(p.is_file() and not p.is_symlink() and p.resolve().is_relative_to(staging.resolve()))
        require(sha(p) == record['sha256'] and stat.S_IMODE(p.stat().st_mode) == 0o600)
        with p.open('rb') as stream:
            sqlite = stream.read(16) == b'SQLite format 3\x00'
        if sqlite:
            with closing(sqlite3.connect(p.as_uri() + '?mode=ro&immutable=1', uri=True)) as connection:
                require(connection.execute('PRAGMA integrity_check').fetchone()[0] == 'ok')
            databases += 1
    return {'files': len(manifest['files']), 'sqlite_checked': databases}


def stage(source, destination):
    require(source.is_dir() and not source.is_symlink() and not destination.exists())
    destination.mkdir(mode=0o700)
    records = []
    for name in ALLOWED:
        root = source / name
        require(root.exists() and not root.is_symlink())
        paths = [root, *sorted(root.rglob('*'))] if root.is_dir() else [root]
        for p in paths:
            mode = p.lstat().st_mode
            require(not stat.S_ISLNK(mode) and (stat.S_ISREG(mode) or stat.S_ISDIR(mode)))
            rel = p.relative_to(source)
            target = destination / rel
            if p.is_dir():
                target.mkdir(parents=True, exist_ok=True, mode=0o700)
                target.chmod(0o700)
            else:
                if p.name.endswith('.lock'):
                    continue
                if p.name.endswith(('-wal', '-shm')):
                    base = p.with_name(p.name[:-4])
                    require(base.is_file())
                    with base.open('rb') as stream:
                        require(stream.read(16) == b'SQLite format 3\x00')
                    continue
                target.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
                with p.open('rb') as stream:
                    is_sqlite = stream.read(16) == b'SQLite format 3\x00'
                if is_sqlite:
                    with closing(sqlite3.connect(p.as_uri() + '?mode=ro', uri=True)) as source_db:
                        with closing(sqlite3.connect(target)) as target_db:
                            source_db.backup(target_db)
                else:
                    shutil.copyfile(p, target)
                target.chmod(0o600)
                s = p.stat()
                records.append({'path': str(rel), 'sha256': sha(target), 'uid': s.st_uid, 'gid': s.st_gid, 'mode': stat.S_IMODE(s.st_mode)})
    (destination / 'manifest.json').write_text(json.dumps({'format': 1, 'consistency': 'beeper-service-stopped', 'files': records}))
    (destination / 'manifest.json').chmod(0o600)
    return check(destination)


# Restored in place at cutover (infra#901). installations.json stays local: it describes the
# pinned binaries installed on this host, not the account state.
RESTORED = ('config.json', 'targets', 'profiles')


def restore(staging, home):
    """Install a verified snapshot over a fresh, never-started, logged-out server state."""
    check(staging)
    manifest = json.loads((staging / 'manifest.json').read_text())
    profile = home / 'profiles/server/server'
    require(home.is_dir() and not home.is_symlink() and (home / 'bin/beeper-server').exists())
    require(not profile.exists() or (profile.is_dir() and not profile.is_symlink() and not any(profile.iterdir())))
    target = home / 'targets/server.json'
    require(target.is_file() and 'auth' not in json.loads(target.read_text()))
    restored = 0
    for record in manifest['files']:
        rel = Path(record['path'])
        if rel.parts[0] not in RESTORED:
            continue
        destination = home / rel
        for ancestor in [destination, *destination.parents]:
            require(not ancestor.is_symlink())
            if ancestor == home:
                break
        destination.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
        fd, temporary = tempfile.mkstemp(dir=destination.parent, prefix='.restore-')
        try:
            with os.fdopen(fd, 'wb') as stream, (staging / rel).open('rb') as source:
                shutil.copyfileobj(source, stream)
            os.chown(temporary, record['uid'], record['gid'])
            os.chmod(temporary, record['mode'])
            os.replace(temporary, destination)
        except BaseException:
            Path(temporary).unlink(missing_ok=True)
            raise
        require(sha(destination) == record['sha256'])
        restored += 1
    require(restored and 'auth' in json.loads(target.read_text()))
    return {'restored': restored}


def command(args, env=None, parse=False):
    result = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env, timeout=600)
    require(result.returncode == 0)
    return json.loads(result.stdout) if parse else None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('phase', choices=('backup', 'restore-check', 'restore'))
    parser.add_argument('--snapshot', help='restore: exact snapshot id taken after the old server stopped')
    args = parser.parse_args()
    try:
        require(os.geteuid() == 0 and os.uname().nodename == 'hyacinth')
        os.umask(0o077)
        require(not PRIVATE.is_symlink())
        PRIVATE.mkdir(mode=0o700, parents=True, exist_ok=True)
        PRIVATE.chmod(0o700)
        env = dict(os.environ, **ENV)
        # Réutiliser le dépôt chiffré déjà initialisé ; aucun init ni rotation.
        command(['restic', 'cat', 'config'], env)
        if args.phase == 'backup':
            import fcntl
            with (PRIVATE / 'beeper.lock').open('a') as lock:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                was_active = subprocess.run(['systemctl', 'is-active', '--quiet', 'beeper-server.service']).returncode == 0
                temporary = Path(tempfile.mkdtemp(prefix='.beeper-', dir=PRIVATE))
                copied = temporary / 'snapshot'
                try:
                    if was_active:
                        command(['systemctl', 'stop', 'beeper-server.service'])
                    try:
                        # Serveur arrêté ; l’API SQLite intègre les WAL persistants à la copie.
                        proof = stage(SOURCE, copied)
                    finally:
                        if was_active:
                            command(['systemctl', 'start', 'beeper-server.service'])
                    require(not STAGE.is_symlink())
                    previous = STAGE.with_name(STAGE.name + '.previous')
                    require(not previous.exists())
                    if STAGE.exists():
                        os.replace(STAGE, previous)
                    os.replace(copied, STAGE)
                    if previous.exists():
                        shutil.rmtree(previous)
                finally:
                    shutil.rmtree(temporary)
                command(['restic', 'backup', str(STAGE), '--host', 'hyacinth', '--tag', 'hyacinth', '--tag', 'beeper-server', '--tag', 'crocus'], env)
                print(json.dumps({'state': 'backed-up', **proof}))
        elif args.phase == 'restore':
            # Cutover only: the old host's server is stopped and this one never ran with an account.
            require(args.snapshot is not None and args.snapshot.isalnum() and 8 <= len(args.snapshot) <= 64)
            for verb in ('is-active', 'is-enabled'):
                require(subprocess.run(['systemctl', verb, '--quiet', 'beeper-server.service']).returncode != 0)
            snapshots = command(['restic', 'snapshots', '--host', 'hyacinth', '--tag', 'hyacinth,beeper-server', '--path', str(STAGE), args.snapshot, '--json'], env, True)
            require(len(snapshots) == 1)
            with tempfile.TemporaryDirectory(prefix='beeper-restore-', dir=PRIVATE) as temporary:
                command(['restic', 'restore', snapshots[0]['id'], '--target', temporary], env)
                proof = restore(Path(temporary) / str(STAGE).lstrip('/'), SOURCE)
                print(json.dumps({'state': 'restored', 'snapshot': snapshots[0]['short_id'], **proof}))
        else:
            snapshots = command(['restic', 'snapshots', '--host', 'hyacinth', '--tag', 'hyacinth,beeper-server', '--path', str(STAGE), '--latest', '1', '--json'], env, True)
            require(len(snapshots) == 1)
            with tempfile.TemporaryDirectory(prefix='beeper-restore-', dir=PRIVATE) as temporary:
                command(['restic', 'restore', snapshots[0]['id'], '--target', temporary], env)
                proof = check(Path(temporary) / str(STAGE).lstrip('/'))
                print(json.dumps({'state': 'restore-verified', **proof}))
        return 0
    except Exception:
        print('{"state":"refused","code":"backup-or-restore-unconfirmed"}')
        return 2


if __name__ == '__main__':
    raise SystemExit(main())
