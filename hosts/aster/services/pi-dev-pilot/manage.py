#!/usr/bin/env python3
"""Pilote fixe Aster/MimiRelation. Dry-run offline ; aucune suppression/reset."""
import argparse
import hashlib
import io
import json
from pathlib import Path
import shlex
import subprocess
import tarfile
import tempfile

HERE = Path(__file__).resolve().parent
CONFIG = json.loads((HERE / 'pilot.json').read_text())
# Pin TUIOS unique de l'infra (version, commit, empreinte du binaire Linux).
TUIOS = json.loads((HERE.parents[3] / 'ops/tuios/release.json').read_text())['tuios']
ROOT = '/srv/pi-worker/runs/mimirelation-tuios-pilot'
HOST = 'root@host.tailnet.example'
assert CONFIG['root'] == ROOT and CONFIG['host'] == HOST and CONFIG['ctid'] == 112


def run(args, **kwargs):
    return subprocess.run(args, check=True, **kwargs)


def remote(*args, capture=False, payload=None):
    # shlex.join produit une commande SSH unique sans expansion locale.
    # Le wrapper Tailscale macOS peut transporter stdout distant sur stderr.
    # Les appels capturés ne lisent que des métadonnées publiques du pilote.
    return run(['tailscale', 'ssh', HOST, shlex.join(args)],
               input=payload, stdout=subprocess.PIPE if capture else None,
               stderr=subprocess.STDOUT if capture else None)


def text(*args):
    return remote(*args, capture=True).stdout.decode().strip()


def verify_tools():
    assert text(CONFIG['pi_executable'], '--version') == CONFIG['pi_version'], 'Pi version drift'
    assert TUIOS['version'] in text('/root/.local/bin/tuios', '--version'), 'TUIOS version drift'
    digest = text('sha256sum', '/root/.local/bin/tuios').split()[0]
    assert digest == TUIOS['linux_x86_64']['binary_sha256'], 'TUIOS binary drift'


def apply(source):
    local_version = run(['tuios', '--version'], capture_output=True, text=True).stdout
    assert TUIOS['version'] in local_version, 'Install declared local TUIOS version first'
    assert text(CONFIG['pi_executable'], '--version') == CONFIG['pi_version'], 'Use existing declared Aster Pi baseline'
    run(['tuios', 'hosts', 'add', CONFIG['tuios_host'], HOST, '--repos-root', ROOT])
    # Le synchroniseur officiel vérifie les checksums de la release et ne redémarre aucun daemon.
    run(['tuios', 'hosts', 'sync', CONFIG['tuios_host'], '--start', '--json'])
    verify_tools()
    remote('install', '-d', '-m', '0700', ROOT, ROOT + '/profile', ROOT + '/sessions')
    exists = remote('sh', '-c', 'test -d ' + ROOT + '/repo/.git && printf yes || printf no', capture=True).stdout
    if exists == b'no':
        commit = run(['git', '-C', str(source), 'rev-parse', 'main'], capture_output=True, text=True).stdout.strip()
        assert commit == CONFIG['seed_commit'], 'Source main differs from declared seed; review pilot.json'
        with tempfile.TemporaryDirectory(prefix='mimirelation-pilot-') as temp:
            bundle = Path(temp) / 'source.bundle'
            run(['git', '-C', str(source), 'bundle', 'create', str(bundle), 'refs/heads/main'])
            remote('dd', 'of=' + ROOT + '/source.bundle', 'status=none', payload=bundle.read_bytes())
        remote('git', 'clone', '--branch', 'main', ROOT + '/source.bundle', ROOT + '/repo')
        remote('git', '-C', ROOT + '/repo', 'remote', 'set-url', 'origin', CONFIG['source_remote'])
    assert text('git', '-C', ROOT + '/repo', 'remote', 'get-url', 'origin') == CONFIG['source_remote']
    archive = io.BytesIO()
    with tarfile.open(fileobj=archive, mode='w') as tar:
        for source_name, target_name in [('settings.json', 'profile/settings.json'),
                                         ('launch.sh', 'launch.sh'), ('context.md', 'context.md'),
                                         ('pilot.json', 'pilot.json')]:
            tar.add(HERE / source_name, arcname=target_name)
    remote('tar', '-xf', '-', '-C', ROOT, payload=archive.getvalue())
    # Références aux credentials existants, jamais de lecture ni copie de leur valeur.
    for name, target in [('models.json', '/srv/pi-worker/runtime/agents/harness/pi/models.json'),
                         ('auth.json', '/etc/pi-worker/pi-harness/auth.json')]:
        link = ROOT + '/profile/' + name
        state = remote('sh', '-c', 'test -e ' + shlex.quote(link) + ' && printf yes || printf no', capture=True).stdout
        if state == b'no':
            remote('ln', '-s', target, link)
        assert text('readlink', link) == target, 'Profile link drift'
    remote('chmod', '0700', ROOT + '/launch.sh')
    check()


def check():
    verify_tools()
    assert text('git', '-C', ROOT + '/repo', 'remote', 'get-url', 'origin') == CONFIG['source_remote']
    remote('git', '-C', ROOT + '/repo', 'cat-file', '-e', CONFIG['seed_commit'] + '^{commit}')
    expected_settings = json.loads((HERE / 'settings.json').read_text())
    runtime_settings = json.loads(text('head', '-c', '65536', ROOT + '/profile/settings.json'))
    # Pi écrit son marqueur de changelog et reformate ce fichier au premier TUI.
    # Les choix fonctionnels restent déclaratifs ; seule cette métadonnée est tolérée.
    assert set(runtime_settings) - set(expected_settings) <= {'lastChangelogVersion'}, 'Unexpected profile settings'
    assert all(runtime_settings.get(k) == v for k, v in expected_settings.items()), 'Pilot settings drift'
    # Changelog metadata can legitimately predate the installed release.
    for name, target in [('launch.sh', 'launch.sh'),
                         ('context.md', 'context.md'), ('pilot.json', 'pilot.json')]:
        expected = hashlib.sha256((HERE / name).read_bytes()).hexdigest()
        assert text('sha256sum', ROOT + '/' + target).split()[0] == expected, 'Pilot source drift: ' + name
    for name, target in [('models.json', '/srv/pi-worker/runtime/agents/harness/pi/models.json'),
                         ('auth.json', '/etc/pi-worker/pi-harness/auth.json')]:
        assert text('readlink', ROOT + '/profile/' + name) == target, 'Profile link drift'
    run(['tuios', 'hosts', 'test', CONFIG['tuios_host']])
    print('Pilot tools, source seed, profile and TUIOS host: verified')


def start():
    check()
    sessions = json.loads(text('/root/.local/bin/tuios', 'ls', '--json'))
    names = [s.get('name') for s in sessions]
    if CONFIG['session'] in names:
        print('Session already exists; attach to it. No agent replayed.')
        return
    remote('/root/.local/bin/tuios', 'new', CONFIG['session'], '--detach', '--cwd', ROOT + '/repo')
    remote('/root/.local/bin/tuios', 'new-window', 'pi', '--session', CONFIG['session'],
           '--cwd', ROOT + '/repo', '--keep-open', '--', ROOT + '/launch.sh')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('mode', nargs='?', default='dry-run', choices=['dry-run', 'apply', 'check', 'start', 'smoke'])
    parser.add_argument('--source', type=Path, default=Path.home() / 'c/mimirelation')
    options = parser.parse_args()
    if options.mode == 'dry-run':
        print(json.dumps(CONFIG, indent=2))
        print('apply: verified TUIOS release + isolated Git seed/profile; existing Pi/credentials reused.')
        print('start: detached TUIOS/Pi session. No Jasmine deployment, Git push or deletion.')
    elif options.mode == 'apply':
        apply(options.source)
    elif options.mode == 'check':
        check()
    elif options.mode == 'start':
        start()
    else:
        check()
        remote(ROOT + '/launch.sh', '--tools', 'read,ls,grep,find', '--no-session', '--print',
               'Pilote en lecture seule : lis package.json et server/chat/runtime.mjs. '
               'Réponds en français en cinq lignes maximum : projet, runtime du chat, '
               'et un petit test de développement pertinent. Aucun changement de fichier.')
