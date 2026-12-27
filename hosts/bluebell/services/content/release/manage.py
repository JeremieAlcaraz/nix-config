#!/usr/bin/env python3
"""MimiContent depuis le Mac : versions compilées et développement à la demande.

  version                      ce qui tourne, et les versions gardées
  deliver [REF]                construit REF (main par défaut) sur Magnolia et l'essaie sur Bluebell,
                               sans toucher à l'app en service
  update [REF] --confirm       deliver, puis bascule ; retour automatique si la version échoue
  rollback --confirm           revient à la version précédente
  dev-on [WORKTREE]            allume le développement et ouvre http://localhost:5274 ;
                               Ctrl-C l'éteint
  dev-off                      éteint le développement (il s'éteint aussi seul après 8 heures)
  switch [REF] --confirm       premier passage à la version compilée
  unswitch --confirm           retour au mode développement d'avant
"""
import argparse
import io
from pathlib import Path
import re
import subprocess
import sys
import tarfile
import time

HERE = Path(__file__).resolve().parent
SERVICE = HERE.parent
BUILDER, HOST = 'magnolia', 'root@bluebell'
DEV_URL = 'http://localhost:5274'
FILES = [HERE / 'app.py', SERVICE / 'content.service', SERVICE / 'content.conf',
         SERVICE / 'content-live-dev.service', SERVICE / 'content-live-dev.conf',
         SERVICE / 'workspace/prepare-runtime.sh']
REMOTE = ('set -eu; stage=$(mktemp -d); trap \'rm -rf "$stage"\' EXIT; '
          'tar --no-same-owner -C "$stage" -xf -; python3 "$stage/app.py" ')
CONFIRMED = {'update', 'rollback', 'switch', 'unswitch'}


def bundle():
    buffer = io.BytesIO()
    with tarfile.open(fileobj=buffer, mode='w') as tar:
        for path in FILES:
            info = tarfile.TarInfo(path.name)
            info.size, info.mode = path.stat().st_size, 0o644
            with open(path, 'rb') as source:
                tar.addfile(info, source)
    return buffer.getvalue()


def app(command, *args):
    status = subprocess.run(['ssh', HOST, REMOTE + ' '.join((command, *args))], input=bundle()).returncode
    if status:
        sys.exit(status)


def build(ref):
    done = subprocess.run(['ssh', '-T', BUILDER, 'bash', '-s', ref], input=(HERE / 'build.sh').read_bytes(),
                          stdout=subprocess.PIPE)
    lines = done.stdout.decode().split()
    if done.returncode or not lines or not re.fullmatch('[0-9a-f]{40}', lines[-1]):
        sys.exit('the build failed on ' + BUILDER)
    return lines[-1]


def deliver(ref):
    commit = build(ref)
    print('built ' + commit, flush=True)
    folder = '/opt/mimicontent/incoming/' + commit
    known = subprocess.run(['ssh', HOST, f'test -d /opt/mimicontent/releases/{commit}']).returncode == 0
    if not known:
        source = subprocess.Popen(['ssh', '-T', BUILDER, f'bash -c "cd ~/.cache/mimicontent-build/out/{commit} && '
                                   'tar -cf - kiwifs.gz COMMIT SHA256SUMS"'], stdout=subprocess.PIPE)
        target = subprocess.run(['ssh', HOST, f'rm -rf {folder} && mkdir -p {folder} && tar --no-same-owner -C {folder} -xf -'],
                                stdin=source.stdout)
        source.stdout.close()
        if source.wait() or target.returncode:
            sys.exit('the delivery to bluebell failed; the running app was not touched')
    app('receive', commit)
    return commit


def dev_on(worktree):
    app('dev-on', *([worktree] if worktree else []))
    tunnel = subprocess.Popen(['ssh', '-N', '-o', 'ExitOnForwardFailure=yes', '-L', '5274:127.0.0.1:5274', HOST])
    try:
        time.sleep(2)
        if tunnel.poll() is None:
            subprocess.run(['open', DEV_URL])
            print(DEV_URL + ' — Ctrl-C to stop')
        tunnel.wait()
    except KeyboardInterrupt:
        print()
    finally:
        tunnel.terminate()
        app('dev-off')


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('command', nargs='?', default='version',
                        choices=['version', 'deliver', 'update', 'rollback', 'dev-on', 'dev-off', 'switch', 'unswitch'])
    parser.add_argument('target', nargs='?')
    parser.add_argument('--confirm', action='store_true')
    a = parser.parse_args()
    if a.target and not re.fullmatch(r'[A-Za-z0-9._/-]+', a.target):
        sys.exit('invalid name: ' + a.target)
    if a.command in CONFIRMED and not a.confirm:
        sys.exit(a.command + ' changes the running app: add --confirm')
    if a.command in ('deliver', 'update', 'switch'):
        commit = deliver(a.target or 'main')
        if a.command != 'deliver':
            app({'update': 'activate'}.get(a.command, a.command), commit)
    elif a.command == 'dev-on':
        dev_on(a.target)
    else:
        app(a.command)


if __name__ == '__main__':
    main()
