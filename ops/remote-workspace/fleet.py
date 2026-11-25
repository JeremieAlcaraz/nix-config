#!/usr/bin/env python3
"""Déclarations locales de capacités/agents ; plans sans réseau et matrice dérivée (#862)."""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
API = 'infra.jeremiealcaraz.com/'
CAPABILITIES = ('remote-access', 'workspace', 'git', 'gitea-api', 'workspace-backup', 'pi', 'hermes', 'tuios', 'gogcli', 'beeper-cli', 'beeper-server')
BASE = {'remote-access', 'workspace', 'git', 'gitea-api', 'workspace-backup', 'tuios'}
# Nature d'une capacité (#921) : « capability » reste le contenant déclaré par host.
KINDS = ('tool', 'service', 'access', 'workspace')
PIN_FORMATS = ('version', 'commit')
NAME = re.compile(r'[a-z][a-z0-9-]{0,62}\Z')


class Invalid(ValueError):
    pass


def require(condition, message):
    if not condition:
        raise Invalid(message)


def load(path):
    # JSON est aussi du YAML ; yq est déjà une dépendance des outils d'inventaire.
    try:
        text = path.read_text()
        try:
            return json.loads(text)
        except json.JSONDecodeError:
            result = subprocess.run(['yq', '-o=json', str(path)], capture_output=True, text=True, timeout=10)
            require(result.returncode == 0, f'{path}: YAML illisible')
            return json.loads(result.stdout)
    except (OSError, json.JSONDecodeError) as exc:
        raise Invalid(f'{path}: déclaration illisible') from exc


def schema_check(root, paths, schema):
    if not paths:
        return
    command = ['check-jsonschema'] if shutil.which('check-jsonschema') else ['uvx', '--offline', 'check-jsonschema']
    result = subprocess.run([*command, '--schemafile', str(root / 'schemas/remote-workspace' / schema),
                             *map(str, paths)], capture_output=True, text=True, timeout=90)
    require(result.returncode == 0, f'schéma {schema} refusé : vérifier les champs des déclarations (aucune valeur affichée)')


def fleet(root=ROOT, schemas=True):
    """Les inventaires frais, jamais hosts/fleet.json, déterminent hosts et workloads."""
    hosts, agents, paths = {}, {}, []
    for inventory_path in sorted((root / 'hosts').glob('*/inventory.yaml')):
        host = inventory_path.parent.name
        inventory = load(inventory_path)
        require(inventory['metadata']['name'] == host, f'{host}: nom inventaire incohérent')
        path = inventory_path.with_name('capabilities.yaml')
        # Nouveaux hosts sans choix : inconnus et sans cible d'installation implicite.
        declaration = load(path) if path.exists() else None
        if path.exists():
            paths.append(path)
        hosts[host] = {'inventory': inventory, 'capabilities': declaration}
    if schemas:
        schema_check(root, paths, 'capabilities-v1.schema.json')
    agent_paths = sorted((root / 'hosts').glob('*/agents/*.yaml'))
    if schemas:
        schema_check(root, agent_paths, 'agent-v1.schema.json')
    for path in agent_paths:
        host = path.parent.parent.name
        agent = load(path)
        require(host in hosts, f'{host}: agent sans inventaire')
        require(agent['name'] == path.stem, f'{path}: nom agent différent du fichier')
        require(agent['name'] not in agents, f'{path}: nom agent dupliqué dans la flotte')
        agents[agent['name']] = {'host': host, 'declaration': agent}
    catalogue = load(root / 'ops/remote-workspace/catalogue.json')
    require(set(catalogue['capabilities']) == set(CAPABILITIES), 'catalogue: capacités incohérentes')
    for cap, config in catalogue['capabilities'].items():
        validate_kind(cap, config)
    groups = load(root / 'ops/remote-workspace/shared-groups.json')
    for group, config in groups.items():
        require(NAME.fullmatch(group), 'groupe partagé invalide')
        require(set(config) == {'agent', 'telegram', 'business_actions'}, f'{group}: champs inconnus')
        if config['agent'] is not None:
            require(config['agent'] in agents, f'{group}: agent partagé absent')
    for host, entry in hosts.items():
        c = entry['capabilities']
        local = [a['declaration'] for a in agents.values() if a['host'] == host]
        if c is None:
            require(not local, f'{host}: agent sans capacités')
            continue
        requested, undecided = set(c['requested']), set(c['undecided'])
        require(not requested & undecided, f'{host}: capacité demandée et indécise')
        for cap in requested:
            require(set(catalogue['capabilities'][cap]['requires']) <= requested,
                    f'{host}: prérequis manquant pour {cap}')
        require(not {'pi', 'hermes'} <= requested, f'{host}: deux moteurs locaux non pris en charge')
        mode = c['assistance']
        require(bool(local) == (mode == 'local'), f'{host}: agents locaux incohérents avec assistance')
        require((mode == 'shared') == ('shared_group' in c), f'{host}: groupe partagé incohérent')
        if mode == 'shared':
            require(c['shared_group'] in groups, f'{host}: groupe partagé inconnu')
        if mode == 'undecided':
            require(not requested, f'{host}: capacités demandées malgré un choix indécis')
        if mode != 'undecided':
            require(not undecided and 'pending_telegram' not in c, f'{host}: indécision incompatible avec assistance')
        if mode == 'local':
            require(BASE <= requested, f'{host}: socle distant incomplet')
        if 'pi_account' in c:
            require('pi' in requested, f'{host}: compte Pi sans capacité Pi')
        for a in local:
            for cap, executable in a.get('executables', {}).items():
                require(cap in requested and '..' not in Path(executable).parts,
                        f'{host}: chemin exécutable incompatible')
            require(a['engine'] in requested, f'{host}: moteur agent non demandé')
            for conn in a['connections'] + a.get('tool_connections', []):
                validate_connection(conn, hosts, root, host)
            for conn in a.get('tool_connections', []):
                require(conn['kind'] == 'service' and conn['target'] in (f'{host}/gogcli', f'{host}/beeper-server'), f'{host}: connexion outil non prise en charge')
                require(conn['target'].split('/')[1] in requested and c.get('agent_tools') == {'profile': 'hermes-pro'}, f'{host}: outil sans capacité déclarée')
            if 'workspace_ref' in a:
                require(a['workspace_ref'] in {w['project'] for w in c.get('workspaces', [])}, f'{host}: workspace référencé absent')
                if a['business_actions'] == 'not-requested':
                    require(not a['connections'], f'{host}: connexions métier sans demande')
                continue
            service = a['workspace']['service']
            if service:
                validate_target(service, hosts)
            w = a['workspace']
            require(not w['checkout'] or w['root'] and Path(w['checkout']).is_relative_to(w['root']),
                    f'{host}: checkout hors workspace')
            for field in ('root', 'checkout', 'ssh_key', 'api_config', 'known_hosts'):
                value = w[field]
                require(not value or '..' not in Path(value).parts and str(Path(value)) == value,
                        f'{host}: chemin non normalisé')
            if w['backup_contract']:
                p = Path(w['backup_contract'])
                require(not p.is_absolute() and '..' not in p.parts and (root / p).is_file(), f'{host}: contrat backup absent')
            if a['business_actions'] == 'not-requested':
                require(not a['connections'], f'{host}: connexions métier sans demande')
            if w['root']:
                for ref in (w['ssh_key'], w['api_config'], w['known_hosts']):
                    require(not ref or not Path(ref).is_relative_to(w['root']), f'{host}: credential dans workspace')
            if w['api_credential']:
                require(w['api_credential'] == 'op://Personal/gitea-workspace', f'{host}: item API non partagé')
        if c.get('workspaces'):
            for workspace_config in c['workspaces']:
                for contract in (workspace_config['backup']['workspace_contract'], workspace_config['backup']['runtime_contract']):
                    if contract:
                        p = Path(contract)
                        require(not p.is_absolute() and '..' not in p.parts and (root / p).is_file(), f'{host}: contrat backup absent')
            require('workspace' in requested, f'{host}: workspace sans capacité demandée')
            sys.path.insert(0, str(Path(__file__).parent))
            import workspace
            try:
                workspace.declarations(host, hosts, agents)
            except ValueError:
                raise Invalid(f'{host}: contrat workspace invalide ; vérifier références et séparation des chemins') from None
    validate_services(catalogue, hosts)
    return hosts, agents, catalogue, groups


def validate_kind(cap, config):
    """Nature explicite et champs cohérents ; références vérifiées par validate_references."""
    kind = config.get('kind')
    require(kind in KINDS, f'catalogue: {cap} sans kind valide ({"|".join(KINDS)})')
    require(('workload' in config) == (kind == 'service'), f'catalogue: {cap} workload réservé et requis pour kind service')
    require(('version_pin' in config) == (kind in ('tool', 'service')), f'catalogue: {cap} version_pin requis pour les tools et services, et réservé à eux')
    if 'version_pin' in config:
        pin = config['version_pin']
        require(isinstance(pin, dict) and set(pin) == {'file', 'path', 'format'}, f'catalogue: {cap} version_pin attend file, path et format')
        require(pin['format'] in PIN_FORMATS, f'catalogue: {cap} format de version inconnu ({"|".join(PIN_FORMATS)})')
    require('used_by' not in config or kind == 'tool', f'catalogue: {cap} used_by réservé aux tools')


def validate_services(catalogue, hosts):
    # Une capacité service demandée par un host doit y correspondre à un workload déclaré.
    for cap, config in catalogue['capabilities'].items():
        if config['kind'] == 'service':
            for host, entry in hosts.items():
                if cap in ((entry['capabilities'] or {}).get('requested') or []):
                    validate_target(f"{host}/{config['workload']}", hosts)


def pinned_version(root, cap, pin):
    p = Path(pin['file'])
    require(not p.is_absolute() and '..' not in p.parts and (root / p).is_file(), f'catalogue: {cap} fichier de version absent')
    value = load(root / p)
    for key in pin['path'].split('.'):
        require(isinstance(value, dict) and key in value, f'catalogue: {cap} version introuvable dans {pin["file"]}')
        value = value[key]
    require(isinstance(value, str) and value, f'catalogue: {cap} version vide')
    if pin['format'] == 'commit':
        require(re.fullmatch(r'[0-9a-f]{40}', value) is not None, f'catalogue: {cap} commit attendu (SHA de 40 caractères)')
    return value


def validate_references(root, catalogue, hosts):
    """Références globales du catalogue : pins de version et services consommateurs (flotte complète)."""
    for cap, config in catalogue['capabilities'].items():
        if 'version_pin' in config:
            pinned_version(root, cap, config['version_pin'])
        for target in config.get('used_by', []):
            validate_target(target, hosts)


def validate_target(target, hosts):
    parts = target.split('/')
    require(len(parts) == 2 and parts[0] in hosts, f'cible service inconnue: {target}')
    workloads = hosts[parts[0]]['inventory']['spec'].get('workloads', [])
    require(parts[1] in {w['name'] for w in workloads}, f'workload inexistant: {target}')


def validate_connection(conn, hosts, root, owner):
    if conn['kind'] == 'service':
        validate_target(conn['target'], hosts)
    else:
        require(conn['target'] in hosts, f'{owner}: cible host inexistante')
    if conn['integration'] is None:
        require(conn['state'] == 'pending' and not conn['permissions'] and conn['credential_ref'] is None,
                f'{owner}: droits ou credential sans intégration')
    else:
        # Le catalogue ne publie pas encore d'intégrations métier activables.
        raise Invalid(f'{owner}: intégration absente du catalogue ; laisser pending')
    for evidence in conn['evidence']:
        p = Path(evidence)
        require(not p.is_absolute() and '..' not in p.parts and (root / p).is_file(), f'{owner}: preuve absente')


def pi_targets(root=ROOT):
    """Adaptateur sans double déclaration pi.json, utilisé par ops/pi/manage.py."""
    result = {}
    for path in sorted((root / 'hosts').glob('*/capabilities.yaml')):
        c = load(path)
        if 'pi_account' not in c:
            continue
        host = path.parent.name
        require(NAME.fullmatch(host) and 'pi' in c['requested'], f'{host}: cible Pi invalide')
        inventory = load(path.with_name('inventory.yaml'))
        os_config = inventory['spec']['os']
        # L'installateur Linux existant ne gère ni NixOS ni Android.
        require(os_config['distribution'] in ('debian', 'ubuntu'), f'{host}: adaptateur Pi incompatible OS')
        account = c['pi_account']
        require(set(account) <= {'user', 'agent_dir', 'transport'} and NAME.fullmatch(account['user']), f'{host}: compte Pi invalide')
        require(account.get('transport', 'ssh') in ('ssh', 'tailscale'), f'{host}: transport Pi invalide')
        require(inventory['metadata']['lifecycle'] == 'active', f'{host}: cible Pi non active')
        require(account['agent_dir'] == '~/.pi/agent', f'{host}: seul le profil global standard est géré par cet adaptateur')
        ssh = (['tailscale', 'ssh', 'root@' + host] if account.get('transport') == 'tailscale' else
               ['ssh', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10', '-o', 'StrictHostKeyChecking=yes',
                '-o', 'ForwardAgent=no', '-o', 'ServerAliveInterval=15', '-o', 'ServerAliveCountMax=2', 'root@' + host])
        result[host] = {'ssh': ssh, 'accounts': [{k: account[k] for k in ('user', 'agent_dir')}],
                        'source': str(path.relative_to(root))}
    return result


def make_plan(host, hosts, agents, catalogue):
    require(host in hosts, f'host inconnu: {host}')
    entry = hosts[host]
    c = entry['capabilities']
    actions = []
    for cap in (c or {}).get('requested', []):
        config = catalogue['capabilities'][cap]
        adapter = config['adapter']
        available = bool(adapter == 'pi' and 'pi_account' in c or adapter == 'workspace' and c.get('workspaces') or adapter == 'agent-tools' and host == 'hyacinth' and c.get('agent_tools') == {'profile': 'hermes-pro'} and entry['inventory']['spec']['resources']['architecture'] == 'amd64') and entry['inventory']['spec']['os']['distribution'] in ('debian', 'ubuntu')
        actions.append({'capability': cap, 'state': 'supported' if available else 'blocked',
                        'adapter': adapter if available else None,
                        'reason': ('Installateur Pi épinglé ; vérification des frontières existantes sur la cible.' if adapter == 'pi' else 'Outils Hermes épinglés ; plan observé et authentification séparée.' if adapter == 'agent-tools' else 'Workspace déclaré ; sélectionner un projet et un plan observé.') if available else config['limitation'],
                        'requires': config['requires'],
                        'apply_effects': ['Installer la release Pi/Node/socle sous /opt/infra/pi',
                                          'Basculer current, conserver previous et mettre à jour /usr/local/bin/pi',
                                          'Ajouter le socle aux settings du compte ' + c['pi_account']['user'],
                                          'Aucun redémarrage ni accès aux données applicatives'] if available and adapter == 'pi' else
                                         (['Installer Beeper Server avec le CLI officiel et préparer son unité système inactive ; connexion et backup séparés' if cap == 'beeper-server' else 'Installer le binaire épinglé et le wrapper du profil Hermes ; authentification séparée'] if available and adapter == 'agent-tools' else
                                          ['Créer/adopter le checkout, les sessions et les lanceurs déclarés ; aucun lancement d’agent'] if available else [])})
    local = [a['declaration'] for a in agents.values() if a['host'] == host]
    return {'host': host, 'assistance': c['assistance'] if c else 'undeclared',
            'capabilities': actions, 'agents': local,
            'undecided': (c or {}).get('undecided', []),
            'runtime_effects': [], 'activation': 'separate',
            'preserve': 'Services, données, sessions, historiques et workspaces existants ; aucune bascule applicative.'}


def digest(root, host, plan):
    # Épingle aussi l'installateur, les pins et toutes les déclarations de la flotte.
    paths = [*root.glob('hosts/*/inventory.yaml'), *root.glob('hosts/*/capabilities.yaml'),
             *root.glob('hosts/*/agents/*.yaml'), *root.glob('ops/pi/*.py'), root / 'ops/pi/release.json',
             *root.glob('ops/pi/runtime/*.json'), *root.glob('ops/remote-workspace/*.py'),
             *root.glob('ops/remote-workspace/*.json'), *root.glob('schemas/remote-workspace/*.json')]
    h = hashlib.sha256(json.dumps(plan, sort_keys=True).encode())
    for p in sorted(paths):
        h.update(str(p.relative_to(root)).encode() + b'\0' + p.read_bytes())
    h.update(host.encode())
    return h.hexdigest()


def render_matrix(hosts, agents, groups):
    lines = ['<!-- Generated by ops/remote-workspace/fleet.py; do not edit. -->',
             '# Agents et accès par hôte', '',
             '✅ = demandé ; ❌ = aucun ajout demandé ; ? = choix incomplet. Ces colonnes décrivent la cible, jamais une installation vérifiée. Aucun ❌ ne demande une désinstallation.', '',
             'Source : `hosts/*/capabilities.yaml` et `hosts/*/agents/*.yaml`. Les inventaires fournissent les rôles et le modèle de code actuel. [Contrat et commandes](../../ops/remote-workspace/README.md) · [Migration](host-capabilities-migration.md).', '',
             '| Host / usage | Pi | Hermes | Partagé | Distant | Workspace | TUIOS | Git | API Gitea | Backup workspace | Telegram | Métier | Vérification |',
             '| --- | :-: | :-: | :-: | :-: | :-: | :-: | :-: | :-: | :-: | :-: | :-: | --- |']
    labels = {'requested': '✅', 'not-requested': '❌', 'conditional': '✅ si agent'}
    for host, entry in sorted(hosts.items()):
        c = entry['capabilities']
        def mark(cap):
            if c is None or cap in c['undecided']:
                return '?'
            return '✅' if cap in c['requested'] else '❌'
        local = [a['declaration'] for a in agents.values() if a['host'] == host]
        mode = (c or {}).get('assistance', 'undeclared')
        if mode == 'shared':
            group = groups[c['shared_group']]
            telegram = labels[group['telegram']] + ' partagé'
            business = labels[group['business_actions']] + ' partagé'
        elif local:
            telegram = '✅' if any(a['channels']['telegram'] == 'requested' for a in local) else '❌'
            business = '✅' if any(a['business_actions'] == 'requested' for a in local) else '❌'
        else:
            telegram = labels.get((c or {}).get('pending_telegram', 'not-requested'), '?')
            business = '❌' if c else '?'
        inventory = entry['inventory']
        description = inventory['metadata']['description'].replace('|', '/')
        columns = [f'[{host}](../../hosts/{host}/) — {description}', mark('pi'), mark('hermes'),
                   ('✅ ' + c['shared_group']) if mode == 'shared' else '❌',
                   *[mark(cap) for cap in ('remote-access', 'workspace', 'tuios', 'git', 'gitea-api', 'workspace-backup')],
                   telegram, business, 'À vérifier' if c and c['requested'] else '—']
        lines.append('| ' + ' | '.join(columns) + ' |')
    lines += ['', 'Un agent partagé est déclaré une seule fois sur son host d’exécution. Aucun dossier `agents/` n’est requis sur ses cibles. Les groupes sans agent affecté restent en attente de placement et de moteur.', '',
              '« À vérifier » reste explicite : aucune preuve live n’est déduite du modèle de code (`remote`, `mutagen`, `sync`, `deployed`) ni d’une sélection. `just capabilities check <host>` produit des observations bornées ; la présence d’un binaire ou d’un fichier ne certifie pas les droits, le provider, le backup ou une restauration.', '',
              '## Remarques conservées', '']
    for host, entry in sorted(hosts.items()):
        note = (entry['capabilities'] or {}).get('note')
        if note:
            lines.append(f'- **{host}** : {note}')
    lines += ['', '## Agents partagés', '']
    for name, group in sorted(groups.items()):
        targets = ', '.join(h for h, e in hosts.items() if (e['capabilities'] or {}).get('shared_group') == name)
        lines.append(f'- **{name}** : {targets}. Agent : {group["agent"] or "placement et moteur à choisir"}. Telegram et actions demandés ; outils et droits à définir.')
    return '\n'.join(lines) + '\n'


def observe(host, hosts, agents):
    c = hosts[host]['capabilities']
    require(c and c['requested'], f'{host}: aucune capacité locale à observer')
    require(hosts[host]['inventory']['metadata']['lifecycle'] == 'active', f'{host}: host non actif')
    local = [a['declaration'] for a in agents.values() if a['host'] == host]
    request = {'capabilities': c['requested'], 'workspaces': [a['workspace'] for a in local if 'workspace' in a] +
                              [w for w in (c or {}).get('workspaces', [])],
               'executables': {cap: [a['executables'][cap] for a in local if cap in a.get('executables', {})]
                               for cap in ('pi', 'hermes', 'tuios')}}
    # Script fixe envoyé à Python : ni commande déclarative ni lecture de secrets.
    probe = Path(__file__).with_name('observe.py').read_text()
    script = 'python3 -c ' + __import__('shlex').quote(probe)
    try:
        result = subprocess.run(['ssh', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10',
                                 '-o', 'StrictHostKeyChecking=yes', '-o', 'ForwardAgent=no', 'root@' + host, script],
                                input=json.dumps(request), capture_output=True, text=True, timeout=30)
        require(result.returncode == 0, f'{host}: observation distante impossible (sortie distante non affichée)')
        return json.loads(result.stdout)
    except (subprocess.TimeoutExpired, json.JSONDecodeError) as exc:
        raise Invalid(f'{host}: observation indisponible ; aucune mutation') from exc


def pi_controller():
    import importlib.util
    path = ROOT / 'ops/pi/manage.py'
    spec = importlib.util.spec_from_file_location('capabilities_pi_controller', path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('phase', choices=['validate', 'plan', 'matrix', 'matrix-check', 'check', 'apply'])
    parser.add_argument('host', nargs='?')
    parser.add_argument('--capability', choices=CAPABILITIES)
    parser.add_argument('--project', help='workspace local explicitement déclaré ; aucune cible implicite')
    parser.add_argument('--plan-sha256')
    parser.add_argument('--observed', action='store_true', help='plan fondé sur la cible, lecture seule')
    parser.add_argument('--plan-file', type=Path, help='plan observé à appliquer avec son empreinte')
    args = parser.parse_args()
    if args.observed and args.phase != 'plan' or args.plan_file and args.phase != 'apply':
        parser.error('--observed réservé au plan ; --plan-file réservé à apply')
    try:
        hosts, agents, catalogue, groups = fleet()
        if args.phase == 'validate':
            validate_references(ROOT, catalogue, hosts)
            print(f'OK : {len(hosts)} hosts, {len(agents)} agents locaux, schémas et références valides')
            return 0
        if args.phase in ('matrix', 'matrix-check'):
            out = ROOT / 'docs/reference/agents-by-host.md'
            text = render_matrix(hosts, agents, groups)
            if args.phase == 'matrix-check':
                require(out.read_text() == text, 'matrice périmée : just capabilities matrix')
            else:
                out.write_text(text)
            print('OK : matrice ' + ('vérifiée' if args.phase == 'matrix-check' else 'générée'))
            return 0
        if args.phase == 'plan' and args.host is None and not args.observed:
            print(json.dumps({'hosts': [make_plan(h, hosts, agents, catalogue) for h in hosts],
                              'runtime_effects': []}, ensure_ascii=False, indent=2))
            return 0
        require(args.host in hosts, 'host explicite connu requis')
        plan = make_plan(args.host, hosts, agents, catalogue)
        if (args.observed or args.plan_file) and args.capability == 'workspace':
            require(args.project and args.project in {w['project'] for w in (hosts[args.host]['capabilities'] or {}).get('workspaces', [])}, 'projet workspace explicite requis')
            sys.path.insert(0, str(Path(__file__).parent))
            import workspace
            expected = json.loads(args.plan_file.read_text()) if args.plan_file else None
            if expected:
                require(args.plan_sha256 == expected.get('sha256'), 'empreinte du plan observé requise')
            value = workspace.controller(ROOT, args.host, args.project, 'apply' if expected else 'plan', expected)
            print(json.dumps(value, ensure_ascii=False, indent=2))
            return (2 if value['blocked'] else 0) if args.observed else (0 if value['state'] in ('changed', 'unchanged') else 2)
        if (args.observed or args.plan_file) and args.capability in ('gogcli', 'beeper-cli', 'beeper-server'):
            import importlib.util
            spec = importlib.util.spec_from_file_location('agent_tools_controller', ROOT / 'ops/agent-tools/manage.py')
            controller = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(controller)
            expected = json.loads(args.plan_file.read_text()) if args.plan_file else None
            if expected:
                require(args.plan_sha256 == expected.get('sha256'), 'empreinte du plan observé requise')
            value = controller.controller(ROOT, args.host, args.capability, 'apply' if expected else 'plan', expected)
            print(json.dumps(value, ensure_ascii=False, indent=2))
            return 2 if value.get('blocked') or value.get('state') in ('partial', 'refused') else 0
        if args.observed or args.plan_file:
            require(args.capability == 'pi', 'plan observé : sélectionner explicitement --capability pi')
            selected = [a for a in plan['capabilities'] if a['capability'] == 'pi']
            require(selected and selected[0]['state'] == 'supported', 'module Pi indisponible ; aucune observation ni mutation')
            require(hosts[args.host]['inventory']['metadata']['lifecycle'] == 'active', 'host non actif')
            controller = pi_controller()
            release = controller.load_release(ROOT / 'ops/pi/release.json')
            expected = json.loads(args.plan_file.read_text()) if args.plan_file else None
            if expected:
                require(args.plan_sha256 == expected.get('sha256'), 'empreinte du plan observé requise')
            value = controller.converge(args.host, pi_targets(ROOT)[args.host], release,
                                       'apply' if args.plan_file else 'plan', expected)
            print(json.dumps(value, ensure_ascii=False, indent=2))
            return (2 if value['blocked'] else 0) if args.observed else (0 if value['state'] in ('changed', 'unchanged') else 2)
        plan['sha256'] = digest(ROOT, args.host, plan)
        if args.phase == 'plan':
            print(json.dumps(plan, ensure_ascii=False, indent=2))
            return 0
        if args.phase == 'check':
            observed = observe(args.host, hosts, agents)
            print(json.dumps(observed, ensure_ascii=False, indent=2))
            return 1 if any(r['state'] in ('unverified', 'not-on-path') for r in observed['observations'].values()) else 0
        require(args.plan_sha256 == plan['sha256'], 'apply refusé : empreinte du plan absente ou périmée')
        selected = [a for a in plan['capabilities'] if not args.capability or a['capability'] == args.capability]
        require(bool(selected), 'aucune capacité demandée sélectionnée')
        require(all(a['state'] == 'supported' for a in selected), 'apply refusé avant mutation : capacités sans adaptateur ; choisir une capacité prise en charge')
        require(len(selected) == 1 and selected[0]['adapter'] == 'pi', 'adaptateur non pris en charge')
        require(hosts[args.host]['inventory']['metadata']['lifecycle'] == 'active', 'host non actif')
        # Un seul apply, jamais de replay automatique ; ops/pi conserve la release précédente.
        require(digest(ROOT, args.host, make_plan(args.host, hosts, agents, catalogue)) == args.plan_sha256, 'sources modifiées depuis le plan')
        return subprocess.run([sys.executable, str(ROOT / 'ops/pi/manage.py'), 'apply', args.host], cwd=ROOT).returncode
    except (KeyError, TypeError):
        print('Contrat malformé : vérifier déclarations et catalogue ; aucune mutation.', file=sys.stderr)
        return 2
    except (ValueError, OSError, subprocess.SubprocessError) as exc:
        print(str(exc), file=sys.stderr)
        return 2


if __name__ == '__main__':
    sys.exit(main())
