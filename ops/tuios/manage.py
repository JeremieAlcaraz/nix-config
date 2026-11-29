#!/usr/bin/env python3
"""Installe le binaire TUIOS officiel épinglé dans release.json sur un hôte Linux.

  plan                  hôtes, chemins et pin, sans rien toucher
  check <host>          compare le binaire installé au pin (version et empreinte)
  install <host>        télécharge l'archive sur le Mac, vérifie archive et binaire,
                        puis remplace le binaire distant de façon atomique en gardant
                        une copie de retour arrière sous /var/tmp

Ne redémarre jamais le daemon : le daemon en cours garde son ancien binaire
jusqu'à `tuios restart-server` (ou `tuios daemon upgrade` depuis 0.13.1),
décision explicite à prendre hôte par hôte.
"""
import argparse
import hashlib
import io
import json
import shlex
import subprocess
import sys
import tarfile
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
RELEASE = json.loads((HERE / 'release.json').read_text())
TUIOS = RELEASE['tuios']


def host(name):
    if name not in RELEASE['hosts']:
        sys.exit(f'hôte inconnu : {name} (connus : {", ".join(RELEASE["hosts"])})')
    return RELEASE['hosts'][name]


def remote(h, script, data=None):
    # tailscale ssh : identité d'hôte garantie par le plan de contrôle, sans known_hosts.
    return subprocess.run(['tailscale', 'ssh', h['ssh'], script],
                          input=data, capture_output=True, check=False)


def binary():
    pin = TUIOS['linux_x86_64']
    with urllib.request.urlopen(pin['archive_url'], timeout=120) as response:
        archive = response.read()
    if hashlib.sha256(archive).hexdigest() != pin['archive_sha256']:
        sys.exit('archive TUIOS : empreinte différente du pin, refus')
    with tarfile.open(fileobj=io.BytesIO(archive), mode='r:gz') as tar:
        members = [m for m in tar.getmembers() if m.isfile() and m.name in ('tuios', './tuios')]
        if len(members) != 1:
            sys.exit('archive TUIOS : binaire tuios absent ou ambigu')
        data = tar.extractfile(members[0]).read()
    if hashlib.sha256(data).hexdigest() != pin['binary_sha256']:
        sys.exit('binaire TUIOS : empreinte différente du pin, refus')
    return data


def observe(name):
    h = host(name)
    path = shlex.quote(h['path'])
    result = remote(h, f'test -f {path} && sha256sum {path} | cut -d" " -f1 && {path} --version | head -2')
    if result.returncode != 0:
        return None, ''
    lines = result.stdout.decode().splitlines()
    return lines[0], ' '.join(lines[1:])


def check(name):
    digest, version = observe(name)
    ok = digest == TUIOS['linux_x86_64']['binary_sha256'] and TUIOS['version'] in version and TUIOS['commit'] in version
    print(f'{name}: tuios ' + ('ok ' + TUIOS['version'] if ok else f'différent ({version or "absent"})'))
    return 0 if ok else 1


def install(name):
    h = host(name)
    data = binary()
    digest, _ = observe(name)
    if digest == TUIOS['linux_x86_64']['binary_sha256']:
        print(f'{name}: tuios {TUIOS["version"]} déjà installé')
        return check(name)
    path = shlex.quote(h['path'])
    staged = shlex.quote(h['path'] + '.next')
    rollback = ''
    if digest:
        # Copie de retour arrière avant tout remplacement ; jamais écrasée.
        backup = shlex.quote('/var/tmp/tuios-' + digest[:16] + '.rollback')
        rollback = f'test -e {backup} || cp -p {path} {backup}; '
    script = (f'set -e; umask 077; {rollback}cat > {staged}; chmod 0755 {staged}; '
              f'test "$(sha256sum {staged} | cut -d" " -f1)" = {TUIOS["linux_x86_64"]["binary_sha256"]}; '
              f'{staged} --version | grep -q {shlex.quote(TUIOS["commit"])}; '
              f'mv -f {staged} {path}')
    result = remote(h, script, data)
    if result.returncode != 0:
        sys.exit(f'{name}: installation refusée ({result.stderr.decode().strip()[:200]})')
    print(f'{name}: tuios {TUIOS["version"]} installé' + (f' (retour arrière /var/tmp/tuios-{digest[:16]}.rollback)' if digest else ''))
    print('Le daemon en cours garde son binaire jusqu’à un redémarrage explicite.')
    return check(name)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('phase', choices=['plan', 'check', 'install'])
    parser.add_argument('host', nargs='?')
    args = parser.parse_args()
    if args.phase == 'plan':
        print(f'TUIOS {TUIOS["version"]} ({TUIOS["commit"][:8]}), binaire {TUIOS["linux_x86_64"]["binary_sha256"][:16]}')
        for name, h in RELEASE['hosts'].items():
            print(f'  {name}: {h["ssh"]}:{h["path"]}')
        return 0
    if not args.host:
        parser.error('hôte requis')
    return install(args.host) if args.phase == 'install' else check(args.host)


if __name__ == '__main__':
    sys.exit(main())
