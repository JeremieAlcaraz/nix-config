#!/usr/bin/env python3
"""Contrôleur ciblé des outils d'agent ; plan observé et secrets séparés (#899)."""
import argparse
import base64
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import shlex
import subprocess
import sys
import tarfile
import tempfile
import urllib.request

ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent
CAPS = ('gogcli', 'beeper-cli', 'beeper-server')
CACHE = Path.home() / '.cache/infra/agent-tools'
# Recreation rehearsal (#901): HYACINTH_CTID other than 136 (production since the #901 cutover) targets that CT through
# `pct exec` on the Proxmox node; the target must then be named hyacinth-rehearsal.
PRODUCTION_CTID = '136'
REHEARSAL_NODE = 'hyacinth-rehearsal'


def transport(host):
    ctid = os.environ.get('HYACINTH_CTID', PRODUCTION_CTID)
    require(ctid.isdigit(), 'invalid-ctid')
    if ctid == PRODUCTION_CTID:
        return ['ssh', '-C', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10', '-o', 'StrictHostKeyChecking=yes',
                '-o', 'ForwardAgent=no', 'root@' + host], host
    node = os.environ.get('HYACINTH_PROXMOX_NODE', 'crocus')
    require(node.replace('-', '').isalnum(), 'invalid-node')
    return ['ssh', '-C', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10', node, 'pct', 'exec', ctid, '--'], REHEARSAL_NODE


def require(ok, code):
    if not ok:
        raise ValueError(code)


def sha(path):
    value = hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            value.update(chunk)
    return value.hexdigest()


def prepare(cap, source):
    pins = json.loads((HERE / 'release.json').read_text())
    pin = pins[cap]
    require(cap in ('gogcli', 'beeper-cli'), 'server-installed-by-cli-on-target')
    CACHE.mkdir(parents=True, exist_ok=True, mode=0o700)
    output = CACHE / pin['binary_sha256']
    if output.is_file() and sha(output) == pin['binary_sha256']:
        return output
    with tempfile.TemporaryDirectory(dir=CACHE) as name:
        work = Path(name)
        binary = work / 'binary'
        if cap == 'gogcli':
            require(source is not None, 'gogcli-source-required')
            def git(*args):
                return subprocess.check_output(['git', '-C', str(source), *args], text=True).strip()
            require(git('rev-parse', 'HEAD') == pin['source_commit'] and not git('status', '--porcelain', '--untracked-files=normal'), 'gogcli-source-not-pinned-clean')
            require(subprocess.check_output(['go', 'version'], cwd=source, text=True).startswith('go version go1.26.5 '), 'gogcli-toolchain-mismatch')
            env = dict(os.environ, GOOS='linux', GOARCH='amd64', CGO_ENABLED='0')
            subprocess.run(['go', 'build', '-trimpath', '-o', str(binary), './cmd/gog'], cwd=source, env=env, check=True)
        else:
            archive = work / 'release.tar.gz'
            urllib.request.urlretrieve(pin['url'], archive)
            require(sha(archive) == pin['sha256'], 'archive-integrity')
            with tarfile.open(archive) as handle:
                entry = handle.getmember('./bin/beeper')
                require(entry.isfile(), 'binary-not-regular')
                binary.write_bytes(handle.extractfile(entry).read())
        require(sha(binary) == pin['binary_sha256'], 'binary-integrity')
        os.replace(binary, output)
    return output


def declarations(root, host, cap):
    require(host == 'hyacinth' and cap in CAPS, 'unsupported-target')
    spec = importlib.util.spec_from_file_location('agent_tools_fleet', root / 'ops/remote-workspace/fleet.py')
    fleet = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(fleet)
    hosts, agents, catalogue, groups = fleet.fleet(root)
    require(hosts[host]['inventory']['metadata']['lifecycle'] == 'active', 'inactive-host')
    require(hosts[host]['inventory']['spec']['os']['distribution'] == 'debian', 'unsupported-os')
    require(cap in hosts[host]['capabilities']['requested'], 'capability-not-requested')
    require(hosts[host]['capabilities'].get('agent_tools') == {'profile': 'hermes-pro'}, 'missing-tools-profile')
    return hosts[host]


def source_digest(root, host):
    paths = [*HERE.glob('*.py'), HERE / 'release.json', root / f'hosts/{host}/capabilities.yaml',
             root / f'hosts/{host}/inventory.yaml', *root.glob(f'hosts/{host}/agents/*.yaml'),
             root / 'ops/remote-workspace/fleet.py', root / 'ops/remote-workspace/catalogue.json',
             *root.glob('schemas/remote-workspace/*-v1.schema.json')]
    h = hashlib.sha256()
    for path in sorted(paths):
        h.update(str(path.relative_to(root)).encode() + b'\0' + path.read_bytes())
    return h.hexdigest()


def controller(root, host, cap, phase='plan', expected=None):
    declarations(root, host, cap)
    pins = json.loads((HERE / 'release.json').read_text())
    code = (HERE / 'target.py').read_text()
    prefix, target_node = transport(host)
    request = {'host': host, 'capability': cap, 'pins': pins, 'phase': phase,
               'source_sha256': source_digest(root, host)}
    if target_node != host:
        request['target_node'] = target_node
    if phase == 'apply':
        require(expected and expected['host'] == host and expected['capability'] == cap and not expected['blocked'], 'approved-plan-required')
        request['expected'] = expected
        if any(op['action'] == 'install' for op in expected['operations']) and cap != 'beeper-server':
            binary = CACHE / pins[cap]['binary_sha256']
            require(binary.is_file() and sha(binary) == pins[cap]['binary_sha256'], 'prepare-binary-first')
            request['payload'] = {'sha256': pins[cap]['binary_sha256'], 'base64': base64.b64encode(binary.read_bytes()).decode()}
    # Through pct exec, the remote shell on the node parses the quoted code once.
    command = [*prefix, 'python3 -c ' + shlex.quote(code)] if prefix[-1] != '--' else [*prefix, 'python3', '-c', shlex.quote(code)]
    result = subprocess.run(command, input=json.dumps(request), text=True, capture_output=True, timeout=420)
    try:
        value = json.loads(result.stdout)
    except ValueError:
        raise ValueError('transport-uncertain-inspect-before-retry' if phase == 'apply' else 'observation-unavailable') from None
    require(result.returncode in (0, 2), 'transport-failed')
    return value


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('phase', choices=('prepare', 'plan', 'apply'))
    parser.add_argument('capability', choices=CAPS)
    parser.add_argument('--source', type=Path)
    parser.add_argument('--plan-file', type=Path)
    parser.add_argument('--plan-sha256')
    args = parser.parse_args()
    try:
        if args.phase == 'prepare':
            print(json.dumps({'prepared': str(prepare(args.capability, args.source))}))
            return 0
        expected = json.loads(args.plan_file.read_text()) if args.plan_file else None
        require(args.phase != 'apply' or expected and args.plan_sha256 == expected.get('sha256'), 'plan-fingerprint-required')
        value = controller(ROOT, 'hyacinth', args.capability, args.phase, expected)
        print(json.dumps(value, indent=2))
        return 2 if value.get('blocked') or value.get('state') in ('partial', 'refused') else 0
    except (ValueError, OSError, subprocess.SubprocessError):
        print(json.dumps({'state': 'refused', 'code': 'control-or-transport-failed', 'replay': 'forbidden-without-observation'}))
        return 2


if __name__ == '__main__':
    sys.exit(main())
