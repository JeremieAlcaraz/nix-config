#!/usr/bin/env python3
"""Promote verified stable Notion CLI releases without changing Hermes or secrets."""
import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import tarfile
import tempfile
import time

ROOT = Path('/opt/ntn')
BASE = 'https://ntn.dev'
TARGET = 'x86_64-unknown-linux-musl'
ENV_FILE = Path('/root/.hermes/.env')
PHASE = 'preflight'
SEMVER = re.compile(r'^v?(\d+)\.(\d+)\.(\d+)$')


def version(value):
    match = SEMVER.fullmatch(value.strip())
    if not match:
        raise ValueError('not a stable semantic version')
    return tuple(map(int, match.groups()))


def atomic_json(path, data):
    fd, tmp = tempfile.mkstemp(prefix='.state-', dir=path.parent)
    try:
        with os.fdopen(fd, 'w') as stream:
            json.dump(data, stream); stream.write('\n'); stream.flush(); os.fsync(stream.fileno())
        os.replace(tmp, path)
        sync_directory(path.parent)
    finally:
        if os.path.exists(tmp): os.unlink(tmp)


def sync_directory(path):
    fd = os.open(path, os.O_DIRECTORY)
    try: os.fsync(fd)
    finally: os.close(fd)


def atomic_link(link, target):
    fd, tmp = tempfile.mkstemp(prefix='.link-', dir=link.parent)
    os.close(fd); os.unlink(tmp)
    try:
        os.symlink(str(target), tmp)
        os.replace(tmp, link)
        sync_directory(link.parent)
    finally:
        if os.path.lexists(tmp): os.unlink(tmp)


def release_for(link):
    if not link.is_symlink():
        if link.exists(): raise ValueError('unmanaged install path')
        return None
    target = link.resolve(strict=True)
    if target.parent != ROOT / 'releases' or not SEMVER.fullmatch(target.name):
        raise ValueError('invalid managed release target')
    if not (target / 'ntn').is_file(): raise ValueError('missing managed binary')
    return target


def download(url, destination, limit):
    # Explicit HTTPS restrictions include redirects; no credential is in this call.
    result = subprocess.run(['curl', '--fail', '--silent', '--show-error', '--location',
                             '--proto', '=https', '--proto-redir', '=https', '--max-time', '60',
                             '--max-filesize', str(limit), '--output', str(destination), url],
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=65)
    if result.returncode or not destination.is_file() or destination.stat().st_size > limit:
        raise RuntimeError('download rejected')


def unpack(archive, checksum, output):
    # Check only the advertised archive, never execute checksum-file instructions.
    fields = checksum.read_text().strip().split()
    if len(fields) != 2 or not re.fullmatch(r'[0-9a-fA-F]{64}', fields[0]) or fields[1].lstrip('*') != archive.name:
        raise ValueError('invalid published checksum')
    if hashlib.sha256(archive.read_bytes()).hexdigest() != fields[0].lower():
        raise ValueError('checksum mismatch')
    expected = f'ntn-{TARGET}/ntn'
    with tarfile.open(archive, 'r:gz') as tar:
        matches = [m for m in tar.getmembers() if m.name.removeprefix('./') == expected]
        if len(matches) != 1 or not matches[0].isreg() or matches[0].size > 256*1024*1024:
            raise ValueError('invalid binary archive member')
        with tar.extractfile(matches[0]) as source, open(output, 'wb') as dest:
            shutil.copyfileobj(source, dest)
    if output.read_bytes()[:4] != b'\x7fELF': raise ValueError('not a Linux executable')
    output.chmod(0o755)


def probe(binary, expected, private):
    # Candidate gets only the Notion token, never Telegram/Clover credentials.
    from dotenv import dotenv_values
    private.mkdir(mode=0o700, parents=True, exist_ok=True)
    token = dotenv_values(ENV_FILE).get('NOTION_API_TOKEN')
    if not token: raise ValueError('Notion credential missing')
    env = {'HOME':str(private), 'PATH':'/usr/bin:/bin', 'NOTION_API_TOKEN':token,
           'NOTION_KEYRING':'0', 'NO_COLOR':'1'}
    def run(arguments):
        global PHASE
        PHASE = 'cli:' + ' '.join(arguments)  # Only fixed non-secret probe arguments.
        result = subprocess.run([str(binary), *arguments], env=env, capture_output=True,
                                text=True, timeout=25)
        if result.returncode: raise RuntimeError('candidate command rejected')
        return result.stdout
    text = run(['--version']).strip()
    match = re.search(r'\b(\d+\.\d+\.\d+)\b', text)
    if not match or version(match[1]) != version(expected): raise ValueError('candidate version mismatch')
    for args in (['api','--help'], ['api','v1/users/me','--help'], ['pages','get','--help']):
        run(args)
    # Authenticated GET; raw user/workspace response is never printed or logged.
    user = json.loads(run(['api','v1/users/me']))
    if user.get('object') != 'user': raise ValueError('Notion authentication probe failed')


def restore_link(link, target):
    if target is not None:
        atomic_link(link, target)
    elif link.is_symlink():
        link.unlink(); sync_directory(link.parent)


def switch(current, previous):
    before_current = release_for(ROOT/'current')
    before_previous = release_for(ROOT/'previous')
    try:
        if previous is not None: atomic_link(ROOT/'previous', previous)
        atomic_link(ROOT/'current', current)
    except Exception:
        restore_link(ROOT/'current', before_current)
        restore_link(ROOT/'previous', before_previous)
        raise


def promote(candidate, selected):
    current = release_for(ROOT / 'current')
    dest = ROOT / 'releases' / selected
    if dest.exists():
        if hashlib.sha256((dest/'ntn').read_bytes()).digest() != hashlib.sha256((candidate/'ntn').read_bytes()).digest():
            raise ValueError('immutable release differs')
        shutil.rmtree(candidate)
    else:
        candidate.chmod(0o755)
        os.rename(candidate, dest)
        sync_directory(dest.parent)
    switch(dest, current)
    return current.name if current else None


def update():
    global PHASE
    current = release_for(ROOT/'current')
    PHASE = 'latest-metadata'
    with tempfile.TemporaryDirectory(prefix='.candidate-', dir=ROOT) as directory:
        private = Path(directory)
        latest = private/'latest.txt'
        download(BASE+'/latest.txt', latest, 128)
        selected = 'v'+'.'.join(map(str,version(latest.read_text())))
        if current and version(selected) < version(current.name): raise ValueError('automatic downgrade refused')
        if current and selected == current.name:
            probe(current/'ntn', selected, private/'home')
            return {'status':'unchanged','version':selected,'probes':'passed'}
        name = f'ntn-{TARGET}.tar.gz'
        archive = private/name; checksum = private/(name+'.sha256')
        PHASE = 'release-download'
        download(f'{BASE}/releases/{selected}/{name}', archive, 256*1024*1024)
        download(f'{BASE}/releases/{selected}/{name}.sha256', checksum, 4096)
        candidate = private/'release';candidate.mkdir(mode=0o755)
        PHASE = 'checksum-and-extract'
        unpack(archive, checksum, candidate/'ntn')
        probe(candidate/'ntn', selected, private/'home')
        PHASE = 'promotion'
        previous = promote(candidate, selected)
        return {'status':'updated','version':selected,'previous_version':previous}


def rollback():
    previous = release_for(ROOT/'previous')
    current = release_for(ROOT/'current')
    if previous is None or current is None: raise ValueError('no previous release')
    with tempfile.TemporaryDirectory(prefix='.rollback-',dir=ROOT) as directory:
        probe(previous/'ntn',previous.name,Path(directory))
    switch(previous, current)
    return {'status':'rolled_back','version':previous.name,'previous_version':current.name}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('mode',choices=('update','check','rollback','dry-run'))
    args = parser.parse_args()
    if args.mode == 'dry-run':
        print('Hyacinth: latest stable official release, SHA-256, isolated probe, atomic promotion, daily timer. No network/secret/mutation.')
        return 0
    if os.geteuid()!=0 or platform.node() not in ('hyacinth','hermes-runner','hyacinth-rehearsal') or platform.machine()!='x86_64':
        print('Refused: updater is restricted to Hyacinth Linux x86_64 root');return 1
    if args.mode == 'check':
        try:
            current=release_for(ROOT/'current');previous=release_for(ROOT/'previous')
            print(json.dumps({'version':current.name if current else None,'previous_version':previous.name if previous else None,
                              'last_operation':json.loads((ROOT/'status.json').read_text()) if (ROOT/'status.json').is_file() else None}))
            return 0 if current else 1
        except Exception:
            print('ntn managed state unavailable; details suppressed');return 1
    ROOT.mkdir(mode=0o755,parents=True,exist_ok=True)
    (ROOT/'releases').mkdir(mode=0o755,exist_ok=True)
    with open(ROOT/'update.lock','a') as lock:
        try: fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        except BlockingIOError:
            print('Update already running; no overlapping operation');return 1
        before_current = release_for(ROOT/'current')
        before_previous = release_for(ROOT/'previous')
        try:
            result=update() if args.mode=='update' else rollback()
            result['time_utc']=time.strftime('%Y-%m-%dT%H:%M:%SZ',time.gmtime())
            atomic_json(ROOT/'status.json',result)
            print(json.dumps(result));return 0
        except Exception:
            # Compensate even a journal failure after promotion, where possible.
            try:
                restore_link(ROOT/'current', before_current)
                restore_link(ROOT/'previous', before_previous)
            except Exception:
                print('Pointer compensation failed; suspend updates and inspect managed state')
            # Do not log exception/subprocess details: they can contain auth or content.
            atomic_json(ROOT/'status.json',{'status':'failed','phase':PHASE,'time_utc':time.strftime('%Y-%m-%dT%H:%M:%SZ',time.gmtime()),
                                           'active_version':release_for(ROOT/'current').name if (ROOT/'current').is_symlink() else None})
            print('ntn operation failed; protected details suppressed; inspect managed state');return 1


if __name__=='__main__':
    raise SystemExit(main())
