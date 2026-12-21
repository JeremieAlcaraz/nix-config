#!/usr/bin/env python3
"""Install/check an opt-in dev shell owned by an inventoried Debian workload."""
import argparse
import json
from pathlib import Path
import re
import shlex
import subprocess

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
PATH = re.compile(r'/[A-Za-z0-9_./-]+\Z')
PROJECT = re.compile(r'[a-z][a-z0-9-]*\Z')
VARIANT = re.compile(r'[a-z0-9][a-z0-9-]*\Z')


def checkout_layout(cfg):
    """<parent>/<project> for the main checkout, <parent>/<project>.<variant> beside it.

    The parent is /srv itself (preferred: /srv/<project>), or <project> / <project>-dev."""
    repo = Path(cfg['repo'])
    assert PROJECT.fullmatch(repo.name) and repo.name != 'repo', 'Main checkout must be named after its project'
    assert str(repo.parent) == '/srv' or repo.parent.name in (repo.name, repo.name + '-dev'), \
        'Checkout parent must be /srv, <project> or <project>-dev'
    variants = cfg.get('variants', [])
    assert len(set(variants)) == len(variants), 'Duplicate checkout variant'
    assert all(VARIANT.fullmatch(v) for v in variants), 'Variant names use lowercase letters, digits and hyphens'
    return [str(repo.parent / (repo.name + '.' + v)) for v in variants]


def declaration(host):
    if not re.fullmatch(r'[a-z][a-z0-9-]*', host):
        raise ValueError('Invalid host name')
    host_dir = REPO / 'hosts' / host
    inventory = json.loads(subprocess.run(
        ['yq', '-o=json', str(host_dir / 'inventory.yaml')],
        check=True, capture_output=True, text=True).stdout)
    assert inventory['metadata']['name'] == host
    spec = inventory['spec']
    profiles = []
    for workload in spec.get('workloads', []):
        source = (host_dir / workload['source']).resolve()
        assert source.is_relative_to(host_dir.resolve()), 'Workload outside host'
        # The profile sits at the workload root or in its workspace/ (dev workshop merged into the app workload).
        for path in [source / 'dev-shell.json', source / 'workspace/dev-shell.json']:
            if path.exists():
                profiles.append((path, workload))
    assert len(profiles) == 1, 'Declare exactly one dev-shell.json under an inventoried workload'
    path, workload = profiles[0]
    cfg = json.loads(path.read_text())
    assert cfg['schema_version'] == 1 and cfg['backend'] == 'debian-apt' and cfg['user'] == 'root'
    assert spec['os']['distribution'] == 'debian', 'This backend targets Debian; Nix hosts use Home Manager'
    paths = [cfg[key] for key in ['state_root', 'repo', 'pi', 'starship']]
    paths += cfg['extra_paths'] + checkout_layout(cfg)
    if cfg.get('agent_socket'):
        paths.append(cfg['agent_socket'])
    assert all(PATH.fullmatch(p) and '..' not in Path(p).parts and p != '/' for p in paths)
    assert any(Path(cfg['state_root']).is_relative_to(p) and cfg['state_root'] != p
               for p in workload['data_paths']), 'Profile must live below an inventoried workload data path'
    assert all(re.fullmatch(r'[a-zA-Z0-9_.@-]+', s) for s in cfg.get('preserve_services', []))
    # Optional workload tooling: Debian package names and exported environment (paths only).
    assert all(re.fullmatch(r'[a-z0-9][a-z0-9.+-]*', p) for p in cfg.get('extra_packages', []))
    assert all(re.fullmatch(r'[A-Z_][A-Z0-9_]*', k) and PATH.fullmatch(v) and '..' not in Path(v).parts
               for k, v in cfg.get('environment', {}).items())
    dns = spec['identity']['tailscale_dns']
    assert re.fullmatch(r'[a-zA-Z0-9.-]+', dns)
    return cfg, cfg['user'] + '@' + dns, path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('host')
    parser.add_argument('mode', nargs='?', choices=['dry-run', 'apply', 'check'], default='dry-run')
    options = parser.parse_args()
    cfg, target, path = declaration(options.host)
    if options.mode == 'dry-run':
        print(json.dumps({'host': options.host, 'target': target,
                          'declaration': str(path.relative_to(REPO)), 'profile': cfg,
                          'variants': checkout_layout(cfg)}, indent=2))
        print('apply: Debian Fish + tools; managed interactive Bash→Fish hook; no daemon restart.')
        return
    payload = {'host': options.host, 'mode': options.mode, 'config': cfg,
               'files': {name: (HERE / name).read_text() for name in ['config.fish', 'starship.toml', 'tools.json']}}
    program = 'PAYLOAD = ' + repr(payload) + '\n' + (HERE / 'install.py').read_text()
    subprocess.run(['tailscale', 'ssh', target, shlex.join(['python3', '-'])],
                   input=program, text=True, check=True)


if __name__ == '__main__':
    main()
