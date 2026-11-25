#!/usr/bin/env python3
"""Observe or converge one explicit Clover development/runtime pilot (#920)."""
from __future__ import annotations

import argparse
import base64
import hashlib
import hmac
import json
import os
from pathlib import Path
import re
import shlex
import subprocess
import sys
import urllib.request

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
SECRETS = ROOT / 'ops' / 'secrets'
sys.path.insert(0, str(SECRETS))
from clover_credential import CredentialError, read_for_apply

REGISTRY = HERE / 'clover-profiles.json'
EXISTING = HERE / 'clover-existing.json'
LEGACY_HOSTS = {'aster-worker': 'aster', 'jasmine-dev': 'jasmine', 'anemone-telegram': 'anemone',
                'anemone-web': 'anemone', 'buttercup-mimibook': 'buttercup',
                'heather-mimihome': 'heather', 'jonquil-mimijob': 'jonquil'}
MODELS_URL = 'https://host.tailnet.example/v1/models'
HOSTS = {'primrose-pi': ('primrose', '/usr/bin/python3'),
         'hyacinth-hermes': ('hyacinth', '/root/c/hermes-agent/venv/bin/python')}


def payload(profile_id):
    registry = REGISTRY.read_bytes()
    config = json.loads(registry)
    if config.get('version') != 1 or set(config['profiles']) != set(HOSTS):
        raise ValueError('invalid-clover-profile-registry')
    migration = b''
    if profile_id in LEGACY_HOSTS:
        migration = EXISTING.read_bytes()
        contracts = json.loads(migration)
        if set(contracts) != set(LEGACY_HOSTS) or contracts[profile_id][0] != LEGACY_HOSTS[profile_id]:
            raise ValueError('invalid-existing-clover-registry')
        contract = contracts[profile_id]
        profile = {'host': contract[0], 'engine': 'existing-pi', 'model': contract[5], 'contract': contract}
        actual = b'{}'
        if profile_id == 'anemone-telegram':
            profile['peers'] = {'anemone-web': contracts['anemone-web']}
        elif profile_id == 'jasmine-dev':
            source = ROOT / 'hosts/jasmine/services/mimirelation-dev'
            models, pilot = [(source / name).read_bytes() for name in ('models.json', 'pilot.json')]
            if (json.loads(models)['providers']['clover']['apiKey'] != contract[9]
                or json.loads(pilot)['credential_file'] != contract[6]):
                raise ValueError('jasmine-dev-source-binding-drift')
            actual = (b'[' + models + b',' + pilot + b']')
    else:
        profile = config['profiles'][profile_id]
        if profile['host'] != HOSTS[profile_id][0]:
            raise ValueError('clover-host-not-allowed')
        source = ROOT / profile['source']
        if not source.resolve().is_relative_to(ROOT / 'hosts'):
            raise ValueError('clover-source-outside-hosts')
        actual = source.read_bytes()
    checker = (ROOT / 'hosts/hyacinth/scripts/configure-models.py').read_bytes() if profile['engine'] == 'hermes' else b''
    def b64(value): return base64.b64encode(value).decode()
    source_graph = {
        'registry': registry, 'declaration': actual, 'checker': checker, 'existing_registry': migration,
        'existing_target': (HERE / 'clover-existing.py').read_bytes() if migration else b'',
        'target': (HERE / 'clover-target.py').read_bytes(),
        'credential': (SECRETS / 'clover_credential.py').read_bytes(), 'controller': Path(__file__).read_bytes(),
    }
    command_source = ('import types\ncredential_module=types.ModuleType("clover_credential")\n'
                      'exec(compile(' + repr(source_graph['credential']) + ',"clover_credential.py","exec"),credential_module.__dict__)\n'
                      'exec(compile(' + repr(source_graph['target']) + ',"clover-target.py","exec"))\n'
                      'exec(compile(' + repr(source_graph['existing_target']) + ',"clover-existing.py","exec"))\nwrapper()\n')
    req = {'id': profile_id, 'profile': profile, 'source': b64(actual), 'checker': b64(checker)}
    digest = hashlib.sha256(json.dumps({k: hashlib.sha256(v).hexdigest() for k,v in source_graph.items()}, sort_keys=True).encode()).hexdigest()
    return req, digest, command_source


def remote(message, code, key=b''):
    ident = message['id']
    if ident in LEGACY_HOSTS:
        host, python = LEGACY_HOSTS[ident], '/usr/bin/python3'
        transport = ['tailscale', 'ssh']
    else:
        host, python = HOSTS[ident]
        transport = ['ssh', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=8', '-o', 'ForwardAgent=no']
    command = shlex.join([python, '-I', '-c', code])
    request = json.dumps(message, separators=(',', ':')).encode() + b'\n' + key
    r = subprocess.run([*transport, 'root@' + host, command], input=request, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=45)
    try:
        result = json.loads(r.stdout)
    except (ValueError, UnicodeError):
        raise RuntimeError('clover-target-result-unconfirmed') from None
    if not result.get('ok') or r.returncode != 0:
        code = result.get('code')
        raise RuntimeError(code if isinstance(code, str) and re.fullmatch('[a-z0-9-]{3,72}',code) else 'clover-target-unverified')
    return result['result']


def plan(profile_id):
    req, source_digest, code = payload(profile_id)
    observed = remote({**req, 'action': 'observe'}, code)
    checked = {'profile': profile_id, 'host': req['profile']['host'], 'model': req['profile']['model'],
               'source_revision': source_digest, 'observed': observed}
    checked['sha256'] = hashlib.sha256(json.dumps(checked, sort_keys=True, separators=(',', ':')).encode()).hexdigest()
    return checked, req, code


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def check_models(req, key):
    wanted = {req['profile']['model']}
    if req['profile']['engine'] == 'hermes':
        declaration = json.loads(base64.b64decode(req['source']))
        routes = declaration['fallback_providers'] + [declaration['auxiliary']['route']]
        routes += declaration['auxiliary']['route'].get('fallback_chain', [])
        wanted.update(route['model'] for route in routes)
    request = urllib.request.Request(MODELS_URL, headers={'Authorization': 'Bearer ' + key.decode('ascii')})
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())
    try:
        with opener.open(request, timeout=12) as response:
            raw = response.read(524289)
            if len(raw) > 524288:
                raise ValueError('catalog-too-large')
            actual = {entry['id'] for entry in json.loads(raw)['data']}
    except (OSError, ValueError, KeyError, TypeError):
        raise ValueError('clover-model-catalog-unverified') from None
    if not wanted <= actual:
        raise ValueError('clover-declared-model-missing')


def apply(profile_id, expected, op='/opt/homebrew/bin/op'):
    if not re.fullmatch('[a-f0-9]{64}', expected or ''):
        raise ValueError('observed-plan-pin-required')
    fresh, req, code = plan(profile_id)
    if not hmac.compare_digest(expected, fresh['sha256']):
        raise ValueError('observed-plan-changed')
    # No password prompt, Desktop fallback, or token on the target. This process
    # is run in the controller's guarded tmux session.
    p = subprocess.run(['/usr/bin/security', 'find-generic-password', '-s', 'infra-clover-controller',
                        '-a', 'op-service-account', '-w'], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                       stderr=subprocess.DEVNULL, timeout=8)
    if p.returncode != 0:
        raise ValueError('clover-controller-keychain-unavailable')
    key = read_for_apply(op, p.stdout.strip().decode('ascii'))
    check_models(req, key)
    if payload(profile_id)[1] != fresh['source_revision']:
        raise ValueError('clover-source-changed-during-apply')
    return remote({**req, 'action': 'apply', 'observed': fresh['observed']}, code, key)


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('phase', choices=('plan','apply','check'))
    ap.add_argument('profile', choices=tuple(HOSTS) + tuple(LEGACY_HOSTS))
    ap.add_argument('--plan-sha256')
    a = ap.parse_args()
    try:
        if a.phase == 'apply':
            result = apply(a.profile, a.plan_sha256)
        else:
            if a.plan_sha256:
                raise ValueError('unexpected-apply-pin')
            result = plan(a.profile)[0]
            if a.phase == 'check':
                result = {'profile': a.profile, **result['observed']}
                if (result['provider'] != 'conform' or result['selection'] != 'conform'
                    or result['credential'] != 'present-unverified'
                    or any(result.get(field, 'declared') != 'declared' for field in ('binding', 'launcher_binding'))):
                    print(json.dumps(result)); return 2
        print(json.dumps(result, indent=2)); return 0
    except (OSError, ValueError, RuntimeError, CredentialError, subprocess.TimeoutExpired) as exc:
        text = str(exc)
        code = text if re.fullmatch('[a-z0-9-]{3,72}', text) else 'clover-operation-unconfirmed'
        print(json.dumps({'profile': a.profile, 'error': code}), file=sys.stderr)
        return 2


if __name__ == '__main__':
    sys.exit(main())
