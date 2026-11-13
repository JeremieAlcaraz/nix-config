#!/usr/bin/env python3
"""Validate and render an offline remote-workspace declaration; no host mutations."""
import argparse
import json
from pathlib import PurePosixPath
import re
import shlex
import sys

NAME = re.compile(r'[a-z][a-z0-9-]{0,62}\Z')
DNS = re.compile(r'[a-z0-9](?:[a-z0-9.-]*[a-z0-9])?\Z')


class DeclarationError(ValueError):
    pass


def require(value, message):
    if not value:
        raise DeclarationError(message)


def keys(obj, expected, where):
    require(isinstance(obj, dict) and set(obj) == set(expected), f'{where}: unexpected or missing fields')


def name(value, where):
    require(isinstance(value, str) and NAME.fullmatch(value), f'{where}: invalid name')
    return value


def absolute(value, where):
    require(isinstance(value, str) and value.startswith('/') and '\x00' not in value, f'{where}: absolute path required')
    p = PurePosixPath(value)
    require(str(p) == value and '..' not in p.parts and value != '/', f'{where}: invalid path')
    return value


def render(config):
    keys(config, ['schema_version', 'host', 'project', 'runtime', 'variants', 'gitea', 'backup'], 'declaration')
    require(type(config['schema_version']) is int and config['schema_version'] == 1, 'unsupported schema')
    project = name(config['project'], 'project')
    host = config['host']
    keys(host, ['name', 'ssh_target'], 'host')
    name(host['name'], 'host.name')
    require(isinstance(host['ssh_target'], str) and '@' in host['ssh_target'], 'invalid SSH target')
    user, dns = host['ssh_target'].split('@', 1)
    require(NAME.fullmatch(user) and DNS.fullmatch(dns) and '..' not in dns, 'invalid SSH target')
    runtime = config['runtime']
    keys(runtime, ['pi', 'provider', 'model'], 'runtime')
    absolute(runtime['pi'], 'runtime.pi')
    for field in ['provider', 'model']:
        require(isinstance(runtime[field], str) and re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._/-]{0,127}', runtime[field]), f'runtime.{field}: invalid')
    variants = config['variants']
    require(isinstance(variants, list), 'variants must be a list')
    for variant in variants:
        name(variant, 'variant')
    require(len(set(variants)) == len(variants), 'duplicate variants')
    gitea = config['gitea']
    keys(gitea, ['origin', 'ssh_key', 'known_hosts', 'api_config'], 'gitea')
    require(isinstance(gitea['origin'], str) and re.fullmatch(r'gitea@[a-z0-9.-]+:[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+\.git', gitea['origin']), 'invalid Git origin')
    for field in ['ssh_key', 'known_hosts', 'api_config']:
        absolute(gitea[field], 'gitea.' + field)
    require(len({gitea['ssh_key'], gitea['known_hosts'], gitea['api_config']}) == 3, 'credential paths must differ')
    backup = config['backup']
    keys(backup, ['restic_config', 'state', 'keep_daily', 'keep_weekly'], 'backup')
    absolute(backup['restic_config'], 'backup.restic_config')
    absolute(backup['state'], 'backup.state')
    for field in ['keep_daily', 'keep_weekly']:
        require(type(backup[field]) is int and 1 <= backup[field] <= 365, f'backup.{field}: invalid retention')
    root = '/srv/' + project + '-dev'
    for path in [gitea['ssh_key'], gitea['known_hosts'], gitea['api_config'], backup['restic_config'], backup['state']]:
        require(not PurePosixPath(path).is_relative_to(root), 'credentials and backup state must be outside workspace')
    checkouts = [root + '/' + project] + [root + '/' + project + '.' + v for v in variants]
    excluded_dirs = ['node_modules', 'dist', '.cache', '.bin', 'pb_data', 'secrets', '_secrets', '.ssh', '.gnupg']
    excluded_files = ['.env*', 'auth.json', '*.pem', '*.key', 'id_rsa*', 'id_ed25519*']
    ssh = shlex.join(['ssh', '-F', '/dev/null', '-i', gitea['ssh_key'], '-o', 'IdentityAgent=none', '-o', 'IdentitiesOnly=yes', '-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=yes', '-o', 'UserKnownHostsFile=' + gitea['known_hosts']])
    return {
        'schema_version': 1, 'host': host, 'project': project, 'root': root,
        'checkouts': checkouts, 'sessions': root + '/sessions', 'profile': root + '/profile',
        'runtime': runtime, 'git': {'origin': gitea['origin'], 'ssh_command': ssh},
        'api_config': gitea['api_config'],
        'backup': {'host': host['name'], 'sources': checkouts + [root + '/sessions', root + '/profile'],
                   'restic_config': backup['restic_config'], 'state': backup['state'],
                   'tag': project + '-workspace', 'exclude_directories': excluded_dirs,
                   'exclude_files': excluded_files, 'keep_daily': backup['keep_daily'], 'keep_weekly': backup['keep_weekly']},
        'effects': [],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('declaration')
    args = parser.parse_args()
    try:
        with open(args.declaration, encoding='utf-8') as f:
            config = json.load(f)
        print(json.dumps(render(config), indent=2))
    except (DeclarationError, OSError, json.JSONDecodeError) as exc:
        print('Invalid declaration: ' + str(exc), file=sys.stderr)
        return 2
    return 0


if __name__ == '__main__':
    sys.exit(main())
