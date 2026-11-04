#!/usr/bin/env python3
"""Relais tuios-open sur Marigold : LaunchAgent à la demande sur un socket Unix.

Installé par darwin-rebuild (home-manager, nix/home/tuios-tools.nix).

  plan      affiche la déclaration
  check     agent chargé, socket privé, relais qui répond (sans rien ouvrir)
"""
import argparse
import json
import os
import socket
import stat
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
INFRA = HERE.parents[3]
LABEL = 'com.jeremiealcaraz.tuios-open'
MODULE = INFRA / 'nix/home/tuios-tools.nix'
HOME = Path.home()
SOCKET = HOME / '.local/state/tuios-open/open.sock'
LOGS = HOME / '.local/log/tuios-open'
AGENT = HOME / 'Library/LaunchAgents' / (LABEL + '.plist')
DOMAIN = f'gui/{os.getuid()}'


def pinned_binary_ok():
    release = json.loads((INFRA / 'ops/tuios-tools/release.json').read_text())
    result = subprocess.run([sys.executable, str(INFRA / 'ops/tuios-tools/manage.py'), 'check', 'marigold'],
                            capture_output=True, text=True)
    ok = 'marigold: tuios-open ok' in result.stdout
    return ok, release['rev'][:7]


def loaded():
    return subprocess.run(['launchctl', 'print', f'{DOMAIN}/{LABEL}'], capture_output=True).returncode == 0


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
    parser.add_argument('phase', choices=['plan', 'check'], nargs='?', default='plan')
    phase = parser.parse_args().phase
    if phase == 'plan':
        print(f'{LABEL} : tuios-open serve (store Nix), à la demande sur {SOCKET} (0600)')
        print(f'déclaré dans {MODULE.relative_to(INFRA)} ; installé par darwin-rebuild switch')
        print(f'agent : {AGENT}, erreurs : {LOGS}/error.log')
        return 0
    return check()


if __name__ == '__main__':
    sys.exit(main())
