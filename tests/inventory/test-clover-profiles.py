#!/usr/bin/env python3
"""Offline pilot convergence: synthetic configuration, identities and transport."""
import importlib.util
from contextlib import nullcontext
import json
from pathlib import Path
import subprocess
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]

def load(name, file):
    spec = importlib.util.spec_from_file_location(name, ROOT / 'ops/remote-workspace' / file)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


target = load('clover_target_test', 'clover-target.py')
controller = load('clover_controller_test', 'clover.py')
exec(compile((ROOT / 'ops/remote-workspace/clover-existing.py').read_bytes(), 'clover-existing.py', 'exec'), target.__dict__)
P = 'primrose-pi'
PREFS = json.loads(controller.REGISTRY.read_bytes())['profiles'][P]
DESIRED = json.loads((ROOT / PREFS['source']).read_bytes())
KEY = b'synthetic_abcdefghijklmnopqrstuvwxyz'


class Rendering(unittest.TestCase):
    def test_new_pi_then_noop_preserves_other_providers(self):
        m = b'{"providers":{"another":{"models":[]}}}'
        s = b'{"packages":["/test/base"],"theme":"custom"}'
        a,b = target.pi_outputs(m, s, DESIRED, PREFS)
        self.assertIn('another',json.loads(a)['providers'])
        self.assertEqual(json.loads(b)['theme'],'custom')
        self.assertEqual(json.loads(b)['defaultModel'],PREFS['model'])
        self.assertEqual(target.pi_outputs(a,b,DESIRED,PREFS),(a,b))

    def test_new_pi_reconstruction_is_stable(self):
        a,b = target.pi_outputs(None,None,DESIRED,PREFS)
        self.assertEqual(target.pi_outputs(a,b,DESIRED,PREFS),(a,b))

    def test_protected_pi_values_and_duplicates_refuse(self):
        for m,s in [(b'{"providers":{"clover":{}}}',None),(None,b'{"defaultModel":"other"}'),(None,b'{"theme":"a","theme":"b"}')]:
            with self.subTest(m=m,s=s), self.assertRaises(ValueError):
                target.pi_outputs(m,s,DESIRED,PREFS)

    def test_hermes_append_preserves_unmanaged_lines_and_noop(self):
        a=b'# unchanged\r\nTOKEN=fake\r\nCUSTOM="quoted"'; b=target.append_env(a,KEY)
        self.assertEqual(b,a+b'\nCLOVER_API_KEY='+KEY+b'\n')
        self.assertEqual(target.env_slot(b),KEY)
        self.assertEqual(target.append_env(b,KEY),b)

    def test_hermes_wrong_key_and_duplicate_never_rewritten(self):
        b=b'CLOVER_API_KEY='+KEY+b'\n'
        with self.assertRaisesRegex(ValueError,'no-rotation'):
            target.append_env(b,KEY+b'2')
        with self.assertRaisesRegex(ValueError,'duplicate'):
            target.append_env(b+b,KEY)


class Existing(unittest.TestCase):
    def run_case(self, ident, prior, *, model=None, legacy=False, peer_drift=False):
        req, _, _ = controller.payload(ident)
        req['action'] = 'observe'
        host, _, root, provider, selection, clover_model, key_path, _, _, command, _ = req['profile']['contract']
        models = {'providers': {'clover': {'baseUrl': target.ENDPOINT, 'api': 'openai-responses',
                                         'apiKey': command, 'models': [{'id': clover_model}]},
                                provider: {'models': [{'id': selection}]}}}
        models['providers']['clover'].update(baseUrl=target.ENDPOINT, api='openai-responses',
                                            apiKey=target.HEAD + target.JASMINE_OLD_KEY if legacy else command)
        settings = {'defaultProvider': provider, 'defaultModel': model or selection}
        meta = {'root': str(Path(root).parent), 'credential_file': target.JASMINE_OLD_KEY if legacy else key_path}
        files = {'models.json': json.dumps(models).encode(), 'settings.json': json.dumps(settings).encode(),
                 'pilot.json': json.dumps(meta).encode()}
        peer = req['profile'].get('peers', {}).get('anemone-web')
        peer_files = files.copy()
        if peer:
            alt = json.loads(files['models.json'])
            alt['providers']['clover']['apiKey'] = peer[9] if not peer_drift else 'unexpected'
            peer_files['models.json'] = json.dumps(alt).encode()
        def read(fd, name, **kw):
            return (peer_files if fd == 44 else files).get(name, prior)
        unit_binding = f'LoadCredential=clover-api-key:{key_path}\n'.encode()
        with (patch.object(target.os, 'geteuid', return_value=0),
              patch.object(target.socket, 'gethostname', return_value=host),
              patch.object(target, 'private_dir', side_effect=lambda path, **kw: nullcontext(44 if peer and path == peer[2] else 43)),
              patch.object(target.pwd, 'getpwnam') as user,
              patch.object(target.grp, 'getgrnam') as group,
              patch.object(target.fcntl, 'flock'),
              patch.object(target, 'read_file', side_effect=read),
              patch.object(target.subprocess, 'run', return_value=subprocess.CompletedProcess([], 0, unit_binding)),
              patch.object(target, 'publish', return_value=True) as publish):
            user.return_value.pw_uid = group.return_value.gr_gid = 0
            req['observed'] = target.existing(req, b'')
            req['action'] = 'apply'
            result = target.existing(req, KEY)
            return result, publish.call_count

    def test_existing_key_is_noop_and_missing_dedicated_key_can_be_installed(self):
        self.assertEqual(self.run_case('aster-worker', KEY)[1], 0)
        self.assertEqual(self.run_case('aster-worker', None)[1], 1)

    def test_anemone_only_telegram_owner_can_reconstruct_and_verifies_web(self):
        self.assertEqual(self.run_case('anemone-telegram', None)[1], 1)
        with self.assertRaisesRegex(ValueError, 'shared-clover-key-install-refused'):
            self.run_case('anemone-web', None)
        with self.assertRaisesRegex(ValueError, 'existing-pi-provider-drift'):
            self.run_case('anemone-telegram', None, peer_drift=True)

    def test_jasmine_reconciles_key_and_only_legacy_dev_links(self):
        self.assertEqual(self.run_case('jasmine-dev', None, legacy=True)[1], 3)
        self.assertEqual(self.run_case('jasmine-dev', KEY)[1], 0)

    def test_drift_and_rotation_are_refused(self):
        with self.assertRaisesRegex(ValueError, 'existing-pi-selection-drift'):
            self.run_case('aster-worker', KEY, model='surprise')
        with self.assertRaisesRegex(ValueError, 'clover-value-differs-no-rotation'):
            self.run_case('aster-worker', KEY + b'2')


class Controller(unittest.TestCase):
    def test_planning_does_not_request_secret_and_pin_is_stable(self):
        observed={'provider':'missing','selection':'missing','credential':'absent'}
        with patch.object(controller,'remote',return_value=observed) as remote, patch.object(controller,'read_for_apply',side_effect=AssertionError('secret access')):
            a,_,_=controller.plan(P)
            b,_,_=controller.plan(P)
        self.assertEqual(a,b)
        self.assertEqual(remote.call_args.args[0]['action'],'observe')
        self.assertNotIn('credential_value',a)

    def test_stale_pin_refuses_before_keychain_or_remote_mutation(self):
        with patch.object(controller,'remote',return_value={}) as remote, patch.object(controller.subprocess,'run',side_effect=AssertionError('keychain access')):
            with self.assertRaisesRegex(ValueError,'observed-plan-changed'):
                controller.apply(P,'0'*64)
        self.assertEqual(remote.call_count,1)

    def test_apply_forwards_only_credential_bytes_not_service_token(self):
        obs={'credential':'present-unverified'}
        with (patch.object(controller,'remote',side_effect=[obs,obs,{'changed':False}]) as remote,
              patch.object(controller.subprocess,'run',return_value=subprocess.CompletedProcess([],0,b'ops_fake_token_for_tests')),
              patch.object(controller,'check_models'),
              patch.object(controller,'read_for_apply',return_value=KEY)):
            plan,_,_=controller.plan(P)
            self.assertEqual(controller.apply(P,plan['sha256']),{'changed':False})
        args=remote.call_args.args
        self.assertEqual(args[0]['action'],'apply')
        self.assertEqual(args[2],KEY)
        self.assertNotIn('ops_fake',json.dumps(args[0]))

    def test_catalog_missing_model_is_refused(self):
        req, _, _ = controller.payload(P)
        with patch.object(controller.urllib.request,'build_opener') as build:
            response = build.return_value.open.return_value.__enter__.return_value
            response.read.return_value = b'{"data":[{"id":"some-other-model"}]}'
            with self.assertRaisesRegex(ValueError,'clover-declared-model-missing'):
                controller.check_models(req,KEY)


if __name__ == '__main__':
    unittest.main(verbosity=2)
