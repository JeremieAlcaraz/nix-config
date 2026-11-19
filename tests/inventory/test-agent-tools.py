#!/usr/bin/env python3
"""Contrats #899 : refus avant mutation, intégrité, état privé et idempotence."""
import base64
import copy
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location('agent_tools_target', ROOT / 'ops/agent-tools/target.py')
T = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(T)


class AgentTools(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name).resolve()
        self.bin = self.root / 'bin'
        self.bin.mkdir()
        self.patches = [patch.object(T, 'STATE', self.root / 'state'), patch.object(T, 'STORE', self.root / 'store'),
                        patch.object(T, 'BIN', self.bin), patch.object(T, 'UNIT', self.root / 'unit'),
                        patch.object(T.os, 'geteuid', return_value=os.getuid()),
                        patch.object(T.platform, 'system', return_value='Linux'),
                        patch.object(T.platform, 'machine', return_value='x86_64'),
                        patch.object(T.platform, 'node', return_value='hyacinth'),
                        patch.object(T, 'run', return_value=b'0.6.4')]
        # apply exige root ; les tests locaux patchent seulement ce contrôle.
        for p in self.patches:
            p.start()
            self.addCleanup(p.stop)
        self.binary = b'\x7fELF' + b'fictional-test-binary'
        self.hash = hashlib.sha256(self.binary).hexdigest()
        self.req = {'host': 'hyacinth', 'capability': 'gogcli', 'source_sha256': 'fixture', 'pins': {
            'gogcli': {'source_commit': 'fictional', 'binary_sha256': self.hash},
            'beeper-cli': {'version': '0.6.4', 'binary_sha256': self.hash}, 'beeper-server': {'version': 'fictional'}},
            'payload': {'sha256': self.hash, 'base64': base64.b64encode(self.binary).decode()}}

    def apply(self, request=None):
        request = copy.deepcopy(request or self.req)
        request['expected'] = T.observe(request)
        # Hors root, remplacer uniquement le guard de cible ; conserver la vraie
        # vérification des propriétaires dans private_directory.
        original = T.require
        with patch.object(T, 'require', side_effect=lambda ok, code: original(True if code == 'wrong-target' else ok, code)):
            return T.apply(request)

    def test_observation_has_no_write(self):
        self.assertEqual(T.observe(self.req)['resources'][0]['state'], 'absent')
        self.assertFalse(T.STORE.exists())
        self.assertFalse(T.STATE.exists())

    def test_initial_install_and_second_apply_preserve_private_state(self):
        result = self.apply()
        self.assertEqual(result['state'], 'changed', result)
        secret = T.STATE / 'google-pro/private-state'
        secret.write_bytes(b'fictional')
        before = {str(p): p.stat().st_mtime_ns for p in T.STORE.rglob('*') if p.name != '.lock'}
        self.assertEqual(self.apply()['state'], 'unchanged')
        self.assertEqual(secret.read_bytes(), b'fictional')
        self.assertEqual(before, {str(p): p.stat().st_mtime_ns for p in T.STORE.rglob('*') if p.name != '.lock'})

    def test_standard_gog_name_uses_professional_wrapper(self):
        self.assertEqual(self.apply()['state'], 'changed')
        self.assertTrue((self.bin / 'gog').is_symlink())
        self.assertEqual(os.readlink(self.bin / 'gog'), str(self.bin / 'gog-pro'))

    def test_alias_only_repair_preserves_binary_and_credentials(self):
        self.apply()
        (self.bin / 'gog').unlink()
        secret = T.STATE / 'google-pro/private-state'
        secret.write_bytes(b'preserve-existing-session')
        binary = T.STORE / 'gogcli/bin/gog'
        receipt = T.STORE / 'gogcli.json'
        before = (binary.stat().st_mtime_ns, receipt.read_bytes())
        request = copy.deepcopy(self.req)
        del request['payload']
        self.assertEqual(T.observe(request)['operations'], [{'action': 'link', 'resource': 'gog-alias'}])
        self.assertEqual(self.apply(request)['state'], 'changed')
        self.assertEqual(before, (binary.stat().st_mtime_ns, receipt.read_bytes()))
        self.assertEqual(secret.read_bytes(), b'preserve-existing-session')
        self.assertEqual(self.apply(request)['state'], 'unchanged')

    def test_unmanaged_standard_name_refused(self):
        (self.bin / 'gog').write_text('preserve-foreign-gog')
        self.assertTrue(T.observe(self.req)['blocked'])
        with self.assertRaisesRegex(T.Refused, 'blocked-plan'):
            self.apply()
        self.assertEqual((self.bin / 'gog').read_text(), 'preserve-foreign-gog')

    def test_standard_name_redirected_elsewhere_refused(self):
        (self.bin / 'gog').symlink_to(self.root / 'other-profile')
        self.assertTrue(T.observe(self.req)['blocked'])

    def test_unmanaged_executable_refused(self):
        (self.bin / 'gog-pro').write_text('existing user configuration')
        self.assertTrue(T.observe(self.req)['blocked'])
        with self.assertRaisesRegex(T.Refused, 'blocked-plan'):
            self.apply()
        self.assertEqual((self.bin / 'gog-pro').read_text(), 'existing user configuration')

    def test_symlink_refused_without_touching_target(self):
        elsewhere = self.root / 'elsewhere'
        elsewhere.write_text('preserve')
        (self.bin / 'gog-pro').symlink_to(elsewhere)
        self.assertTrue(T.observe(self.req)['blocked'])
        self.assertEqual(elsewhere.read_text(), 'preserve')

    def test_binary_change_is_conflict(self):
        self.apply()
        (T.STORE / 'gogcli/bin/gog').write_bytes(b'changed')
        self.assertTrue(T.observe(self.req)['blocked'])

    def test_version_change_has_no_upgrade(self):
        self.apply()
        self.req['pins']['gogcli']['source_commit'] = 'new-version'
        value = T.observe(self.req)
        self.assertTrue(value['blocked'])
        self.assertEqual(value['resources'][0]['state'], 'version-different')

    def test_stale_source_plan_refused_before_payload(self):
        request = copy.deepcopy(self.req)
        request['expected'] = T.observe(request)
        request['source_sha256'] = 'changed'
        with patch.object(T.os, 'geteuid', return_value=0), self.assertRaisesRegex(T.Refused, 'stale-plan'):
            T.apply(request)
        self.assertFalse((T.STORE / 'gogcli').exists())

    def test_payload_hash_must_match_pin(self):
        self.req['payload']['base64'] = base64.b64encode(b'\x7fELFreplacement').decode()
        self.req['payload']['sha256'] = hashlib.sha256(b'\x7fELFreplacement').hexdigest()
        self.assertEqual(self.apply()['state'], 'partial')
        self.assertTrue(T.observe(self.req)['blocked'])
        self.assertFalse((self.bin / 'gog-pro').exists())

    def test_interrupted_install_never_replayed(self):
        with patch.object(T, 'install_binary', side_effect=TimeoutError):
            self.assertEqual(self.apply()['state'], 'partial')
        self.assertTrue(T.observe(self.req)['blocked'])
        with self.assertRaisesRegex(T.Refused, 'blocked-plan'):
            self.apply()

    def test_server_requires_conform_cli(self):
        self.req['capability'] = 'beeper-server'
        self.assertTrue(T.observe(self.req)['blocked'])
        T.run.assert_not_called()

    def test_secret_directory_symlink_refused(self):
        T.STATE.symlink_to(self.root / 'somewhere')
        self.assertEqual(self.apply()['state'], 'partial')
        self.assertFalse((self.bin / 'gog-pro').exists())

    def test_cli_receipt_does_not_contain_auth_or_private_state(self):
        self.req['capability'] = 'beeper-cli'
        result = self.apply()
        self.assertEqual(result['state'], 'changed', result)
        receipt = json.loads((T.STORE / 'beeper-cli.json').read_text())
        self.assertEqual(set(receipt), {'pin', 'tree', 'wrapper'})
        self.assertFalse((T.STATE / 'beeper/.beeper').exists())

    def test_rehearsal_target_must_match_its_own_name(self):
        # #901: the rehearsal CT is accepted only when explicitly named as target_node.
        self.req['target_node'] = 'hyacinth-rehearsal'
        self.req['expected'] = T.observe(self.req)
        with patch.object(T.os, 'geteuid', return_value=0):
            with self.assertRaisesRegex(T.Refused, 'wrong-target'):
                T.apply(copy.deepcopy(self.req))
            self.assertFalse(T.STORE.exists())
            with patch.object(T.platform, 'node', return_value='hyacinth-rehearsal'):
                # Past the target guard; the non-root test owner then stops it safely.
                self.assertEqual(T.apply(copy.deepcopy(self.req))['state'], 'partial')

    def test_unknown_target_node_refused(self):
        self.req.update(phase='plan', target_node='somewhere-else')
        with patch('sys.stdin') as stdin, patch('builtins.print') as out:
            stdin.read.return_value = json.dumps(self.req)
            self.assertEqual(T.main(), 2)
        self.assertIn('unsupported-target-node', out.call_args[0][0])

    def test_pinned_server_archive_installed_without_feed(self):
        # #901: the server comes from the pinned archive (SHA512), never "latest" from the feed.
        import io, tarfile
        self.req['capability'] = 'beeper-cli'
        self.assertEqual(self.apply()['state'], 'changed')
        server = b'\x7fELF' + b'fictional-server'
        buf = io.BytesIO()
        with tarfile.open(fileobj=buf, mode='w:gz') as tar:
            info = tarfile.TarInfo('beeper-server-9.9.9-linux-x64/beeper-server')
            info.size, info.mode = len(server), 0o755
            tar.addfile(info, io.BytesIO(server))
        data = buf.getvalue()
        pin = {'version': '9.9.9', 'channel': 'stable', 'environment': 'production', 'feed_url': 'https://feed.invalid',
               'url': 'https://archive.invalid/s.tar.gz', 'sha512': base64.b64encode(hashlib.sha512(data).digest()).decode()}
        req = copy.deepcopy(self.req)
        req['capability'] = 'beeper-server'
        req['pins']['beeper-server'] = pin
        del req['payload']
        home = T.STATE / 'beeper/.beeper'

        def fake_run(args, **kwargs):
            if 'targets' in args:
                (home / 'targets').mkdir(parents=True, exist_ok=True)
                (home / 'targets/server.json').write_text(json.dumps({'type': 'server', 'baseURL': 'http://127.0.0.1:23373', 'dataDir': str(home / 'profiles/server/server')}))
            return b''
        opened = []

        def fake_open(request, timeout=None):
            opened.append(request.full_url)
            self.assertTrue(request.get_header('User-agent'))
            return io.BytesIO(data)
        with patch.object(T, 'run', side_effect=fake_run), patch.object(T.urllib.request, 'urlopen', side_effect=fake_open):
            result = self.apply(req)
            self.assertEqual(result['state'], 'changed', result)
            self.assertEqual(opened, [pin['url']])
            link = home / 'bin/beeper-server'
            self.assertEqual(link.read_bytes(), server)
            self.assertEqual(json.loads((home / 'installations.json').read_text())['server']['version'], '9.9.9')
            self.assertEqual(self.apply(req)['state'], 'unchanged')
            self.assertEqual(opened, [pin['url']])

    def test_pinned_server_archive_integrity_refused(self):
        import io
        self.req['capability'] = 'beeper-cli'
        self.apply()
        req = copy.deepcopy(self.req)
        req['capability'] = 'beeper-server'
        req['pins']['beeper-server'] = {'version': '9.9.9', 'channel': 'stable', 'environment': 'production',
                                        'feed_url': 'x', 'url': 'https://archive.invalid', 'sha512': 'bad'}
        with patch.object(T.urllib.request, 'urlopen', return_value=io.BytesIO(b'tampered')):
            result = self.apply(req)
        self.assertEqual(result, {**result, 'state': 'partial', 'code': 'server-archive-integrity'})
        self.assertFalse((T.STATE / 'beeper/.beeper/apps').exists())
        self.assertEqual([p.name for p in (T.STATE / 'beeper').iterdir() if p.name.startswith('.server-install')], [])

    def test_wrapper_clears_ambient_google_account(self):
        wrapper = T.wrapper('gogcli')
        self.assertIn('not k.startswith("GOG_")', wrapper)
        self.assertIn('you@example.com', wrapper)
        self.assertIn('s.st_uid==os.geteuid()', wrapper)
        self.assertIn('0o600', wrapper)


if __name__ == '__main__':
    unittest.main()
