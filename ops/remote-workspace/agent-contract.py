#!/usr/bin/env python3
"""Valide/projette le contrat d'étude #880. JSON uniquement, aucune opération distante.

Ce format d'exemple ne remplace ni les YAML Agent/v1 ni le prototype plan.py.
Il ne produit pas de commandes exécutables ou d'autorisation d'activation.
"""
import argparse
import json
from pathlib import PurePosixPath
import re
import sys


class Invalid(ValueError):
    pass


def require(value, code):
    if not value:
        raise Invalid(code)


def fields(value, expected):
    require(isinstance(value, dict) and set(value) == set(expected.split()), 'invalid-fields')


def name(value):
    require(isinstance(value, str) and re.fullmatch(r'[a-z][a-z0-9-]{0,62}', value), 'invalid-name')
    return value


def path(value):
    require(isinstance(value, str) and re.fullmatch(r'/[A-Za-z0-9_./-]+', value), 'invalid-path')
    p = PurePosixPath(value)
    require(str(p) == value and value != '/' and not {'.', '..'} & set(value.split('/')), 'invalid-path')
    return p


def overlaps(a, b):
    return a == b or a in b.parents or b in a.parents


def reference(value):
    require(isinstance(value, str) and re.fullmatch(r'hosts/[a-z][a-z0-9-]*/[A-Za-z0-9_./-]+', value), 'invalid-reference')
    require('..' not in value.split('/') and str(PurePosixPath(value)) == value, 'invalid-reference')
    return value


def render(config):
    fields(config, 'contract_version host project workspace agent access backup')
    require(type(config['contract_version']) is int and config['contract_version'] == 1, 'invalid-version')
    host, project = name(config['host']), name(config['project'])
    ws = config['workspace']
    fields(ws, 'root checkout adoption')
    root, checkout = path(ws['root']), path(ws['checkout'])
    require(ws['adoption'] in ('new', 'existing'), 'invalid-adoption')
    if ws['adoption'] == 'new':
        require(str(root) == f'/srv/{project}-dev' and str(checkout) == f'{root}/{project}', 'workspace-convention')
    require(root in checkout.parents, 'checkout-outside-root')
    backup = config['backup']
    fields(backup, 'workspace_contract runtime_contract')
    reference(backup['workspace_contract'])
    if backup['runtime_contract'] is not None:
        reference(backup['runtime_contract'])
    agent = config['agent']
    runtime = None
    if agent is not None:
        fields(agent, 'engine role executable profile resources service')
        engine, role = agent['engine'], agent['role']
        require(engine in ('pi', 'hermes'), 'invalid-engine')
        require(role in ('development-cli', 'existing-service'), 'invalid-role')
        executable, profile, resources = path(agent['executable']), path(agent['profile']), path(agent['resources'])
        require(not overlaps(profile, checkout), 'profile-overlaps-checkout')
        require(not overlaps(resources, root) and not overlaps(resources, profile), 'resources-overlap-state')
        require(not overlaps(executable, root) and not overlaps(executable, profile), 'executable-overlaps-state')
        if role == 'development-cli':
            require(agent['service'] is None, 'cli-service-forbidden')
            expected = root / ('profile' if engine == 'pi' else 'hermes-home')
            require(profile == expected, 'cli-profile-must-be-private')
        else:
            # Seule la référence au gateway Hermes existant est définie par cette étude.
            require(engine == 'hermes', 'service-integration-undefined')
            require(not overlaps(profile, root), 'service-state-overlaps-workspace')
            fields(agent['service'], 'host unit')
            require(agent['service']['host'] == host, 'service-host-mismatch')
            require(agent['service']['unit'] == 'hermes-gateway.service', 'unknown-service')
        if engine == 'pi':
            require(str(resources) == '/opt/infra/pi/current/base', 'single-pi-base-required')
            require(backup['runtime_contract'] is None, 'pi-runtime-backup-not-separate')
            sessions = [str(root / 'sessions')]
            environment = {'PI_CODING_AGENT_DIR': str(profile)}
            composition = {'base': str(resources), 'project': str(checkout / '.pi'), 'trust': 'explicit-before-load'}
        else:
            require(backup['runtime_contract'] is not None, 'hermes-runtime-backup-required')
            sessions = [str(profile / 'state.db'), str(profile / 'sessions')]
            environment = {'HERMES_HOME': str(profile)}
            composition = {'skills': str(resources), 'project_context': str(checkout / 'AGENTS.md')}
        require(all(not overlaps(path(session), checkout) for session in sessions),
                'sessions-overlap-checkout')
        runtime = {'engine': engine, 'role': role, 'executable': str(executable), 'cwd': str(checkout),
                   'profile': str(profile), 'environment': environment, 'sessions': sessions,
                   'session_scope': 'private-workspace' if role == 'development-cli' else 'shared-service',
                   'resources': composition, 'service': agent['service'], 'launch_verified': False}
    else:
        require(backup['runtime_contract'] is None, 'no-agent-runtime-backup')
    access = config['access']
    fields(access, 'ssh_key known_hosts api_config requested_operations')
    credentials = [path(access[k]) for k in ('ssh_key', 'known_hosts', 'api_config')]
    require(len(set(credentials)) == 3, 'access-path-collision')
    for credential in credentials:
        require(not overlaps(credential, root), 'access-overlaps-workspace')
        if runtime:
            require(not overlaps(credential, path(runtime['profile'])), 'access-overlaps-profile')
    operations = access['requested_operations']
    require(isinstance(operations, list) and all(isinstance(o, str) for o in operations), 'invalid-operations')
    require(set(operations) <= {'git:read', 'git:write', 'issues:read', 'issues:write'}
            and len(operations) == len(set(operations)), 'invalid-operations')
    return {'contract_version': 1, 'host': host, 'project': project, 'workspace': dict(ws),
            'runtime': runtime, 'access': {**access, 'use_mac_ssh_agent': False, 'permissions_verified': False},
            'backup': {**backup, 'restore_verified': False,
                       'workspace_sources': [str(checkout)] + ([runtime['profile'], *runtime['sessions']]
                           if runtime and runtime['engine'] == 'pi' else [])},
            'activation': 'separate-approval', 'effects': [], 'certified': False}


def render_many(configs):
    results = [render(config) for config in configs]
    for i, a in enumerate(results):
        for b in results[i + 1:]:
            if a['host'] != b['host']:
                continue
            require(a['project'] != b['project'], 'duplicate-workspace')
            require(not overlaps(path(a['workspace']['root']), path(b['workspace']['root'])), 'workspace-collision')
            ra, rb = a['runtime'], b['runtime']
            for owner, other in ((a, b), (b, a)):
                owned = [owner['access'][k] for k in ('ssh_key', 'known_hosts', 'api_config')]
                if other['runtime']:
                    require(all(not overlaps(path(p), path(other['runtime']['profile'])) for p in owned),
                            'access-overlaps-other-profile')
                if owner['runtime']:
                    rt = owner['runtime']
                    owned += [rt['profile'], rt['executable'],
                              rt['resources']['base' if rt['engine'] == 'pi' else 'skills']]
                require(all(not overlaps(path(p), path(other['workspace']['root'])) for p in owned),
                        'cross-workspace-path')
            same_service = (ra and rb and ra['role'] == rb['role'] == 'existing-service'
                            and ra['service'] == rb['service'])
            if ra and rb and (same_service or overlaps(path(ra['profile']), path(rb['profile']))):
                require(ra['role'] == rb['role'] == 'existing-service'
                        and all(ra[k] == rb[k] for k in ('profile', 'executable', 'service'))
                        and ra['resources']['skills'] == rb['resources']['skills']
                        and a['backup']['runtime_contract'] == b['backup']['runtime_contract'],
                        'profile-collision')
    return results


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('declarations', nargs='+')
    args = parser.parse_args()
    try:
        configs = []
        for filename in args.declarations:
            with open(filename, encoding='utf-8') as f:
                configs.append(json.load(f))
        print(json.dumps(render_many(configs), ensure_ascii=False, indent=2))
        return 0
    except (Invalid, OSError, ValueError, TypeError):
        # Ne pas réafficher de valeur ni d'exception issue d'un document invalide.
        print('Contrat agent invalide ; vérifier champs, chemins et responsabilités.', file=sys.stderr)
        return 2


if __name__ == '__main__':
    sys.exit(main())
