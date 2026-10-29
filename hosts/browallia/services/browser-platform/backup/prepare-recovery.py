#!/usr/bin/env python3
"""Fixed-host coherent recovery bundle. Invoked over SSH as root; no secret output."""
import hashlib
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import tarfile
import time
import uuid

ROOT = Path('/var/lib/browser-platform-recovery')
DB = Path('/var/lib/browser-broker/browser-broker.sqlite')
SERVICES = ('browser-gui.service', 'browser-broker.service')
SOURCES = (
    'var/lib/browser-platform/profiles/scraping',
    'var/lib/browser-platform/.local/share/keyrings',
    'var/lib/browser-broker/browser-broker.sqlite',
    'etc/browser-platform',
    'etc/browser-broker',
    'etc/opt/chrome/policies/managed/browser-platform.json',
)
OMIT = {'SingletonLock', 'SingletonCookie', 'SingletonSocket', 'DevToolsActivePort',
        'Cache', 'Code Cache', 'GPUCache', 'DawnCache', 'ShaderCache', 'GrShaderCache',
        'Crashpad', 'Crash Reports', 'BrowserMetrics', 'component_crx_cache', 'extensions_crx_cache'}


def run(*args, **kwargs):
    return subprocess.run(args, check=True, capture_output=True, **kwargs)


def assert_idle():
    db = sqlite3.connect(f'file:{DB}?mode=ro', uri=True)
    try:
        leases = db.execute("SELECT count(*) FROM leases WHERE status='active' AND expires_at_ms>?", (int(time.time()*1000),)).fetchone()[0]
        jobs = db.execute("SELECT count(*) FROM cleanup_jobs WHERE status != 'completed'").fetchone()[0]
        if leases or jobs:
            raise RuntimeError('BROKER_NOT_IDLE')
    finally:
        db.close()


def archive_filter(info):
    if any(p in OMIT for p in Path(info.name).parts):
        return None
    if not (info.isfile() or info.isdir() or info.issym() or info.islnk()):
        return None
    return info


def main():
    if os.geteuid() != 0 or run('hostname', text=True).stdout.strip() != 'browallia':
        raise RuntimeError('WRONG_HOST_OR_USER')
    for service in SERVICES:
        run('systemctl', 'is-active', '--quiet', service)
    for source in SOURCES:
        if not Path('/'+source).exists():
            raise RuntimeError('MISSING_RECOVERY_SOURCE')
    assert_idle()
    os.umask(0o077)
    ROOT.mkdir(mode=0o700, exist_ok=True)
    if ROOT.is_symlink() or ROOT.stat().st_mode & 0o077:
        raise RuntimeError('UNSAFE_RECOVERY_ROOT')
    job = ROOT / ('pre-migration-' + uuid.uuid4().hex)
    job.mkdir(mode=0o700)
    stopped = []
    try:
        run('systemctl', 'stop', 'browser-broker.service'); stopped.append('browser-broker.service')
        assert_idle()
        run('systemctl', 'stop', 'browser-gui.service'); stopped.append('browser-gui.service')
        for service in SERVICES:
            state = run('systemctl', 'show', service, '-p', 'ActiveState', '--value', text=True).stdout.strip()
            if state != 'inactive':
                raise RuntimeError('SERVICE_NOT_STOPPED')
        if subprocess.run(['pgrep', '-u', 'browser', '-f', 'chrome'], capture_output=True).returncode == 0:
            raise RuntimeError('CHROME_STILL_RUNNING')
        db=sqlite3.connect(f'file:{DB}?mode=ro',uri=True)
        if db.execute('PRAGMA integrity_check').fetchall() != [('ok',)]:
            raise RuntimeError('BROKER_DATABASE_INVALID')
        # SQLite backup includes any committed WAL pages without changing the source.
        database_copy = job/'broker.sqlite'
        target_db = sqlite3.connect(database_copy)
        db.backup(target_db)
        target_db.close()
        db.close()
        archive = job/'browallia-recovery.tar.gz'
        with tarfile.open(archive, 'w:gz', dereference=False) as tar:
            for source in SOURCES:
                actual = database_copy if source == 'var/lib/browser-broker/browser-broker.sqlite' else Path('/'+source)
                tar.add(actual, arcname=source, filter=archive_filter)
        digest=hashlib.file_digest(archive.open('rb'), 'sha256').hexdigest()
        receipt={'version':1, 'host':'browallia', 'archive':str(archive), 'bytes':archive.stat().st_size,
                 'sha256':digest, 'sources':list(SOURCES), 'chrome':run('google-chrome','--version',text=True).stdout.strip()}
        (job/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
    finally:
        # Restore only services successfully stopped by this operation; no data rollback.
        for service in reversed(stopped):
            run('systemctl','start',service)
    for service in SERVICES:
        run('systemctl','is-active','--quiet',service)
    print(json.dumps(receipt))


if __name__ == '__main__':
    try:
        main()
    except Exception as exc:
        # Bounded diagnostics: raw exceptions may include private paths or data.
        print(json.dumps({'error':type(exc).__name__, 'code':str(exc) if isinstance(exc, RuntimeError) else 'COMMAND_OR_IO_FAILED'}))
        raise SystemExit(1)
