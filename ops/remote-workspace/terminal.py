#!/usr/bin/env python3
"""Accès Mac/SSH et session TUIOS épinglée (ops/tuios/release.json), sans redémarrage de daemon.

L'installation de TUIOS et la première création de session restent explicites.
Une session existante exige sa preuve locale d'appartenance ; aucune adoption par nom.
"""
import fcntl
import json
import os
from pathlib import Path
import subprocess
from workspace import Target, require, run
import convergence as cv

# Pin unique : joint au bundle distant sous ce nom, lu depuis ops/tuios en local.
_HERE = Path(__file__).resolve().parent
_PIN = _HERE / 'tuios-release.json'
TUIOS = json.loads((_PIN if _PIN.is_file() else _HERE.parent / 'tuios/release.json').read_text())['tuios']


def access_plan(p, variant=''):
    require(not variant or variant in p['variants'], 'undeclared-variant')
    name = p['project'] + ('.' + variant if variant else '')
    require(not p['runtime'] or p['runtime']['role'] == 'development-cli', 'existing-service-terminal-forbidden')
    executable = p['terminal_executable']
    return {'host': p['host'], 'project': p['project'], 'variant': variant, 'executable': executable,
            'session': name, 'checkout': p['workspace']['checkout'] + ('.' + variant if variant else ''),
            'launcher': p['workspace']['root'] + '/bin/' + name,
            'ssh_alias': 'Host ' + name + '\n  HostName ' + p['host'] + '\n  User root\n  ForwardAgent no\n  RequestTTY force\n  RemoteCommand ' + executable + ' attach ' + name + '\n',
            'mac_argv': ['ssh', '-t', '-o', 'ForwardAgent=no', 'root@' + p['host'],
                         executable, 'attach', name],
            'created': False, 'daemon_restart': False}


def sessions(executable):
    # ls est documenté sans auto-start. Code 3 = daemon arrêté/sessions sauvegardées.
    env = {'PATH': '/usr/local/bin:/usr/bin:/bin', 'HOME': os.environ['HOME'], 'LANG': 'C.UTF-8'}
    try:
        result = subprocess.run([executable, 'ls', '--json'], env=env, capture_output=True, timeout=15)
        require(result.returncode in (0, 3), 'tuios-observation-unknown')
        data = json.loads(result.stdout)
        require(isinstance(data, list), 'tuios-observation-shape')
        return data, result.returncode == 0
    except (OSError, ValueError, subprocess.TimeoutExpired):
        raise cv.Refused('tuios-observation-unknown') from None


def ensure(p, source, variant=''):
    value = access_plan(p, variant)
    target = Target()
    # Même verrou que l'application : une commande ne peut pas lancer un fichier
    # dont la convergence change simultanément. Aucun retry de création incertaine.
    lock = target.check_chain('/var/lib/infra/host-capabilities/.lock')
    require(lock.parent.is_dir(), 'workspace-not-prepared')
    with lock.open('a') as handle:
        fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
        require(all(r['state'] == 'conform' for r in target.resources(p)), 'workspace-not-conform')
        version = run([value['executable'], '--version']).decode()
        if p['runtime']:
            rt = p['runtime']
            require(Path(rt['executable']).is_file(), 'agent-runtime-not-installed')
            resources = rt['resources']['base' if rt['engine'] == 'pi' else 'skills']
            require(Path(resources).is_dir(), 'agent-resources-not-installed')
        require(TUIOS['version'] in version and TUIOS['commit'] in version, 'unsupported-tuios-build')
        rows, running = sessions(value['executable'])
        matching = [r for r in rows if r.get('name') == value['session']]
        receipt = target.check_chain(p['workspace']['root'] + '/.tuios' + ('.' + variant if variant else '') + '.json')
        if matching:
            require(len(matching) == 1 and running and not matching[0].get('saved', False), 'session-stopped-or-ambiguous')
            require(receipt.is_file(), 'foreign-session')
            from access import private_file
            known = json.loads(private_file(str(receipt)))
            require(known == {'session': value['session'], 'id': matching[0]['id']}, 'foreign-session-id')
            return {**value, 'state': 'reused', 'id': matching[0]['id']}
        require(not receipt.exists(), 'session-disappeared-observe-before-recreate')
        run([value['executable'], 'new', value['session'], '--detach', '--cwd', value['checkout']], timeout=30)
        rows, running = sessions(value['executable'])
        matching = [r for r in rows if r.get('name') == value['session']]
        require(running and len(matching) == 1, 'session-creation-unconfirmed')
        # La preuve est écrite avant le lancement du CLI : une interruption ne
        # déclenche pas un second CLI lors d'un prochain ensure.
        record = {'session': value['session'], 'id': matching[0]['id']}
        target.atomic_write(str(receipt), json.dumps(record) + '\n', 0o600)
        if p['runtime']:
            run([value['executable'], 'new-window', p['project'] + '-agent', '--session', value['session'],
                 '--cwd', value['checkout'], '--no-focus', '--', value['launcher']], timeout=30)
        return {**value, 'state': 'created', 'created': True, 'id': matching[0]['id'], 'agent_loading': 'unverified'}
