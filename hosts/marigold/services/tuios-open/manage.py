#!/usr/bin/env python3
"""Relais tuios-open sur Marigold : LaunchAgent à la demande sur un socket Unix.

  plan      affiche ce qui serait installé
  install   (re)charge le LaunchAgent ; tuios-open doit être installé et épinglé
  check     agent chargé, socket privé, relais qui répond (sans rien ouvrir)
"""
import argparse
import json
import os
import plistlib
import socket
import stat
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
INFRA = HERE.parents[3]
LABEL = 'com.jeremiealcaraz.tuios-open'
CONFIG = json.loads((HERE / 'config.json').read_text())
HOME = Path.home()
BINARY = HOME / '.local/bin/tuios-open'
SOCKET = HOME / CONFIG['socket']
LOGS = HOME / '.local/log/tuios-open'
AGENT = HOME / 'Library/LaunchAgents' / (LABEL + '.plist')
DOMAIN = f'gui/{os.getuid()}'


def pinned_binary_ok():
    release = json.loads((INFRA / 'ops/tuios-tools/release.json').read_text())
    result = subprocess.run([sys.executable, str(INFRA / 'ops/tuios-tools/manage.py'), 'check', 'marigold'],
                            capture_output=True, text=True)
    ok = 'marigold: tuios-open ok' in result.stdout
    return ok, release['rev'][:7]


def render():
    text = (HERE / 'launchagent.plist').read_text()
    for key, value in {'__BINARY__': BINARY, '__SOCKET__': SOCKET, '__LOGS__': LOGS}.items():
        text = text.replace(key, str(value))
    return plistlib.loads(text.encode())


def loaded():
    return subprocess.run(['launchctl', 'print', f'{DOMAIN}/{LABEL}'], capture_output=True).returncode == 0


def install():
    ok, rev = pinned_binary_ok()
    if not ok:
        sys.exit(f'tuios-open absent ou non épinglé : lancer d’abord `just tuios-tools install marigold` ({rev})')
    for directory in (SOCKET.parent, LOGS):
        directory.mkdir(parents=True, exist_ok=True)
        directory.chmod(0o700)
    AGENT.parent.mkdir(parents=True, exist_ok=True)
    tmp = AGENT.with_suffix('.plist.tmp')
    tmp.write_bytes(plistlib.dumps(render()))
    os.replace(tmp, AGENT)
    if loaded():
        subprocess.run(['launchctl', 'bootout', f'{DOMAIN}/{LABEL}'], check=True, capture_output=True)
    SOCKET.unlink(missing_ok=True)
    subprocess.run(['launchctl', 'bootstrap', DOMAIN, str(AGENT)], check=True, capture_output=True)
    print(f'{LABEL} chargé, socket {SOCKET}')
    return check()


def probe():
    """Envoie un lien refusé : prouve que launchd lance le relais, sans rien ouvrir."""
    with socket.socket(socket.AF_UNIX) as s:
        s.settimeout(5)
        s.connect(str(SOCKET))
        s.sendall(b'tuios-open-check\n')
        return s.recv(200).decode().strip()


def check():
    problems = []
    ok, _ = pinned_binary_ok()
    if not ok:
        problems.append('binaire tuios-open absent ou différent de la version épinglée')
    if not loaded():
        problems.append('LaunchAgent non chargé')
    if not SOCKET.exists() or not stat.S_ISSOCK(SOCKET.stat().st_mode):
        problems.append('socket absent')
    elif stat.S_IMODE(SOCKET.stat().st_mode) != 0o600:
        problems.append(f'socket en mode {oct(stat.S_IMODE(SOCKET.stat().st_mode))}, attendu 0o600')
    elif stat.S_IMODE(SOCKET.parent.stat().st_mode) != 0o700:
        problems.append('dossier du socket non privé')
    else:
        try:
            reply = probe()
            if not reply.startswith('err '):
                problems.append(f'réponse inattendue du relais : {reply!r}')
        except OSError as error:
            problems.append(f'relais muet : {error}')
    for problem in problems:
        print('KO', problem)
    if not problems:
        print('ok : agent chargé, socket privé, relais qui répond et refuse un non-lien')
    return 1 if problems else 0


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('phase', choices=['plan', 'install', 'check'], nargs='?', default='plan')
    phase = parser.parse_args().phase
    if phase == 'plan':
        print(f'{LABEL} : {BINARY} serve, à la demande sur {SOCKET} (0600)')
        print(f'agent : {AGENT}, erreurs : {LOGS}/error.log')
        return 0
    return install() if phase == 'install' else check()


if __name__ == '__main__':
    sys.exit(main())
