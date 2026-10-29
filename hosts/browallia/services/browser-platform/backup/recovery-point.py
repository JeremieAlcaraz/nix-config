#!/usr/bin/env python3
"""Prepare and verify a one-off Browallia recovery point using the existing Mac Restic access.

Dry-run by default. This is a migration prerequisite, not the automatic backup certification #813.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import sqlite3
import subprocess
import sys
import tarfile
import uuid

HERE = Path(__file__).resolve().parent
PROFILES = Path.home()/'c/browser/profiles'
sys.path.insert(0, str(PROFILES/'scripts'))
from backup_common import restic_environment

SSH = ['tailscale', 'ssh', 'jeremie@browallia']
RECOVERY = Path.home()/'data/browser/recovery/browallia'
REMOTE_PATH = re.compile(r'/var/lib/browser-platform-recovery/pre-migration-[a-f0-9]{32}/browallia-recovery\.tar\.gz')


def checked_archive_restore(archive: Path, destination: Path):
    """Restore regular data only; record links separately without following them."""
    destination.mkdir(mode=0o700)
    destination = destination.resolve()
    count = 0
    links = []
    with tarfile.open(archive, 'r:gz') as tar:
        members = tar.getmembers()
        seen = set()
        for member in members:
            path = Path(member.name)
            if path.is_absolute() or '..' in path.parts or member.name in seen:
                raise ValueError('UNSAFE_ARCHIVE_MEMBER')
            seen.add(member.name)
            if not (member.isfile() or member.isdir() or member.issym() or member.islnk()):
                raise ValueError('UNSUPPORTED_ARCHIVE_MEMBER')
        # Never materialize links: an old absolute native-host link must not escape staging.
        for member in members:
            target = destination/member.name
            if member.issym() or member.islnk():
                links.append({'name':member.name, 'target':member.linkname})
                continue
            if any(parent.is_symlink() for parent in target.parents if destination in parent.parents):
                raise ValueError('STAGING_LINK_PARENT')
            if member.isdir():
                target.mkdir(mode=0o700, parents=True, exist_ok=True)
            elif member.isfile():
                target.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
                with tar.extractfile(member) as source, target.open('xb') as handle:
                    shutil.copyfileobj(source, handle)
                target.chmod(0o600)
                count += 1
    (destination/'links-manifest.json').write_text(json.dumps(links,indent=2)+'\n')
    profile=destination/'var/lib/browser-platform/profiles/scraping'
    for name in ['Local State','Default/Preferences']:
        value=json.loads((profile/name).read_text())
        if not isinstance(value, dict):
            raise ValueError('INVALID_CHROME_METADATA')
    keyring=destination/'var/lib/browser-platform/.local/share/keyrings'
    if not keyring.is_dir() or not any(p.is_file() for p in keyring.iterdir()):
        raise ValueError('MISSING_KEYRING')
    database=destination/'var/lib/browser-broker/browser-broker.sqlite'
    db=sqlite3.connect(f'file:{database}?mode=ro',uri=True)
    try:
        if db.execute('PRAGMA integrity_check').fetchall()!=[('ok',)]:
            raise ValueError('INVALID_RESTORED_DATABASE')
    finally:
        db.close()
    return {'regular_files':count, 'links_recorded':len(links), 'sqlite_integrity':'ok',
            'chrome_metadata':'ok', 'keyring_present':True}


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--apply',action='store_true')
    args=parser.parse_args()
    if not args.apply:
        print('Browallia only: require idle broker; briefly stop broker and GUI; archive profile, Linux keyring, service configuration and SQLite backup; restart services. Copy through SSH into ~/data/browser/recovery/browallia; encrypt in the existing browser-profiles Restic repository with separate host/component tags; restore exact snapshot archive to isolation; compare SHA-256 and validate regular files, metadata and SQLite. No profile activation, pruning, timer, or remote backup credentials.')
        return 0
    env=restic_environment()
    subprocess.run(['restic','cat','config'],env=env,stdout=subprocess.DEVNULL,check=True)
    os.umask(0o077)
    RECOVERY.mkdir(parents=True,mode=0o700,exist_ok=True)
    run=RECOVERY/uuid.uuid4().hex
    run.mkdir(mode=0o700)
    # A remote interpreter must be approved/inspectable by the execution guard before this step.
    prepared=subprocess.run([*SSH,'sudo python3 -'],input=(HERE/'prepare-recovery.py').read_text(),
                            capture_output=True,text=True,check=True)
    receipt=json.loads(prepared.stdout)
    remote=receipt['archive']
    if not REMOTE_PATH.fullmatch(remote) or not re.fullmatch('[a-f0-9]{64}',receipt['sha256']):
        raise ValueError('INVALID_REMOTE_RECEIPT')
    archive=run/'browallia-recovery.tar.gz'
    with archive.open('xb') as handle:
        subprocess.run([*SSH,'sudo cat '+remote],stdout=handle,stderr=subprocess.PIPE,check=True)
    digest=hashlib.file_digest(archive.open('rb'),'sha256').hexdigest()
    if digest!=receipt['sha256'] or archive.stat().st_size!=receipt['bytes']:
        raise ValueError('TRANSFER_MISMATCH')
    # Receipt and command output stay private, outside Git.
    (run/'source-receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
    result=subprocess.run(['restic','backup',str(archive),'--host','browallia','--tag','component:browser-host-recovery',
                           '--tag','purpose:pre-migration','--json'],env=env,capture_output=True,text=True,check=True)
    (run/'restic-backup.jsonl').write_text(result.stdout)
    summary=[json.loads(line) for line in result.stdout.splitlines() if line.strip()]
    ids=[item['snapshot_id'] for item in summary if item.get('message_type')=='summary' and item.get('snapshot_id')]
    if len(ids)!=1 or not re.fullmatch('[a-f0-9]{64}',ids[0]):
        raise ValueError('NO_UNIQUE_SNAPSHOT')
    restored=run/'restored-browallia-recovery.tar.gz'
    with restored.open('xb') as handle:
        subprocess.run(['restic','dump',ids[0],str(archive)],env=env,stdout=handle,stderr=subprocess.PIPE,check=True)
    if hashlib.file_digest(restored.open('rb'),'sha256').hexdigest()!=digest:
        raise ValueError('RESTIC_RESTORE_MISMATCH')
    report=checked_archive_restore(restored,run/'isolated-restore')
    report.update(snapshot=ids[0],archive_sha256=digest,activation_performed=False,
                  browser_launch_tested=False,automatic_backup_configured=False)
    (run/'verification.json').write_text(json.dumps(report,indent=2)+'\n')
    print(json.dumps({'snapshot':ids[0], 'report':str(run/'verification.json'), **report}))
    return 0


if __name__=='__main__':
    try:
        raise SystemExit(main())
    except Exception as exc:
        print('Recovery operation stopped: '+type(exc).__name__+'. Inspect private receipts; do not automatically replay.',file=sys.stderr)
        raise SystemExit(1)
