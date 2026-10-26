#!/usr/bin/env python3
"""Converge uniquement onboot d'un guest existant, sans démarrage/redémarrage."""
from __future__ import annotations

import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]


def plan(root, host):
    if not re.fullmatch(r'[a-z][a-z0-9-]*', host):
        raise ValueError('invalid host')
    inventory = json.loads(subprocess.check_output(
        ['yq', '-o=json', str(root / 'hosts' / host / 'inventory.yaml')], text=True))
    kind = inventory['kind']
    if kind not in ('proxmox-lxc', 'proxmox-qemu'):
        raise ValueError('only existing LXC/QEMU guests are supported')
    if inventory['metadata']['name'] != host or inventory['metadata']['lifecycle'] != 'active':
        raise ValueError('only the exact active inventory host is supported')
    spec = inventory['spec']
    family = 'lxc' if kind == 'proxmox-lxc' else 'qemu'
    config = spec.get(family, {})
    if not isinstance(config.get('onboot'), bool):
        raise ValueError('onboot must be explicitly declared as a boolean')
    if config.get('expected_state', 'running') != 'running':
        raise ValueError('intentionally stopped guests are excluded')
    placement = spec['placement']
    node = placement['hypervisor']
    guest_id = placement['ctid' if family == 'lxc' else 'vmid']
    if placement['platform'] != 'proxmox' or not re.fullmatch(r'[a-z][a-z0-9-]*', node):
        raise ValueError('invalid Proxmox placement')
    if type(guest_id) is not int or guest_id < 100:
        raise ValueError('invalid guest ID')
    return {'host': host, 'node': node, 'type': family, 'id': guest_id,
            'onboot': int(config['onboot'])}


def normalized(config):
    return {k: v for k, v in config.items() if k not in ('digest', 'onboot')}


def fingerprint(config):
    return hashlib.sha256(json.dumps(normalized(config), sort_keys=True).encode()).hexdigest()


class LiveBackend:
    def __init__(self, target):
        self.target = target
        self.path = '/nodes/{node}/{type}/{id}'.format(**target)

    def call(self, method, suffix, *args):
        # No shell interpolation; validated placement, fixed API paths and flags.
        result = subprocess.run(['ssh', '-n', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10',
                                 'root@' + self.target['node'], 'pvesh', method,
                                 self.path + suffix, *args, '--output-format=json'],
                                capture_output=True, text=True, timeout=30)
        if result.returncode:
            raise RuntimeError('Proxmox command failed; inspect current state before retrying')
        # Proxmox may print a human update banner for a successful set even
        # with --output-format=json. Only GET responses are JSON documents.
        return json.loads(result.stdout) if method == 'get' else None

    def config(self):
        return self.call('get', '/config')

    def status(self):
        return self.call('get', '/status/current')

    def set_onboot(self, value, digest):
        self.call('set', '/config', '--onboot', str(value), '--digest', digest)


def validate_before(target, config, status):
    if config.get('template') or config.get('lock'):
        raise ValueError('template or locked guest refused')
    if config.get('hostname', config.get('name')) != target['host']:
        raise ValueError('live identity differs from inventory')
    if status.get('status') != 'running':
        raise ValueError('guest must already be running; no power actions are supported')
    if not config.get('digest'):
        raise ValueError('missing CAS configuration digest')


def converge(target, backend, evidence_dir, apply):
    before, status = backend.config(), backend.status()
    validate_before(target, before, status)
    if int(before.get('onboot', 0)) == target['onboot']:
        print(f"OK {target['host']}: onboot={target['onboot']} (no mutation)")
        return
    if not apply:
        raise ValueError('onboot drift')
    evidence_dir.mkdir(parents=True, exist_ok=True, mode=0o700)
    stamp = datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%S%fZ')
    path = evidence_dir / f"{stamp}-{target['host']}.json"
    # No raw VM config: it may contain cloud-init credentials.
    receipt = {'target': target, 'before_onboot': int(before.get('onboot', 0)),
               'before_digest': before['digest'], 'other_config_sha256': fingerprint(before),
               'before_uptime': status['uptime'], 'phase': 'attempting'}
    with open(path, 'x', opener=lambda p, flags: os.open(p, flags, 0o600)) as stream:
        json.dump(receipt, stream, indent=2)
    print(f'Evidence: {path}', flush=True)
    backend.set_onboot(target['onboot'], before['digest'])
    after, final_status = backend.config(), backend.status()
    if int(after.get('onboot', 0)) != target['onboot'] or normalized(before) != normalized(after):
        raise ValueError('unexpected configuration after mutation; no automatic retry/rollback')
    if final_status.get('status') != 'running' or final_status['uptime'] < status['uptime']:
        raise ValueError('unexpected power-state/uptime change')
    receipt.update(phase='verified', after_digest=after['digest'], after_uptime=final_status['uptime'])
    path.write_text(json.dumps(receipt, indent=2) + '\n')
    print(f"OK {target['host']}: onboot={target['onboot']}; other config unchanged; no restart")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('host')
    parser.add_argument('mode', nargs='?', default='dry-run', choices=('dry-run', 'check', 'apply'))
    parser.add_argument('--confirm')
    parser.add_argument('--root', type=Path, default=ROOT)
    parser.add_argument('--evidence-dir', type=Path, default=Path.home() / '.local/state/infra/guest-onboot')
    args = parser.parse_args()
    try:
        target = plan(args.root, args.host)
        if args.mode == 'dry-run':
            print(json.dumps(target, sort_keys=True))
            print('DRY RUN: onboot only; no SSH, start, stop, restart or other flags')
            return 0
        if args.mode == 'apply' and args.confirm != f"{args.host}:{target['id']}":
            raise ValueError('apply requires --confirm HOST:ID')
        converge(target, LiveBackend(target), args.evidence_dir, args.mode == 'apply')
        return 0
    except (ValueError, KeyError, OSError, RuntimeError, subprocess.SubprocessError) as error:
        print(f'Guest onboot failed: {error}', file=sys.stderr)
        return 1


if __name__ == '__main__':
    raise SystemExit(main())
