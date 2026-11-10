#!/usr/bin/env python3
"""Credential lifecycle and refusal cases without a live forge or real secrets."""
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch
import contextlib
import io

SOURCE = Path(__file__).resolve().parents[2] / 'hosts/jasmine/services/mimirelation-dev/gitea-access.py'
spec = importlib.util.spec_from_file_location('access879', SOURCE)
a = importlib.util.module_from_spec(spec)
spec.loader.exec_module(a)


class AccessTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        a.STATE = self.root / 'credentials'
        a.CHECKOUT = self.root / 'checkout'
        subprocess.run(['git', 'init', '-q', str(a.CHECKOUT)], check=True)
        self.mask = os.umask(0o077)
        self.payload = {'account': a.ACCOUNT, 'scopes': a.SCOPES, 'api_token': 'a' * 40}

    def tearDown(self):
        os.umask(self.mask)
        self.temp.cleanup()

    def test_prepare_install_and_restore_on_fresh_host(self):
        public = a.prepare()['public_key']
        backup = {**a.export_bundle(), **self.payload}
        a.install(self.payload)
        self.assertEqual((a.STATE / 'tea.json').stat().st_mode & 0o777, 0o600)
        first = a.STATE
        a.STATE = self.root / 'restored'
        a.CHECKOUT = self.root / 'fresh-checkout'
        subprocess.run(['git', 'init', '-q', str(a.CHECKOUT)], check=True)
        a.restore(backup)
        self.assertEqual((a.STATE / a.KEY).read_bytes(), (first / a.KEY).read_bytes())
        self.assertEqual((a.STATE / (a.KEY + '.pub')).read_text().strip(), public)
        self.assertIn('IdentityAgent=none', a.ssh_command())
        with self.assertRaisesRegex(AssertionError, 'RESTORE_TARGET_EXISTS'):
            a.restore(backup)

    def test_verify_detects_token_and_key_drift_without_writing(self):
        a.prepare()
        bundle = {**a.export_bundle(), **self.payload}
        a.install(bundle)
        self.assertEqual(a.verify_bundle(bundle), {'credential_matches_source': True})
        with self.assertRaisesRegex(AssertionError, 'CONFIG_DRIFT'):
            a.verify_bundle({**bundle, 'api_token': 'b' * 40})
        with self.assertRaisesRegex(AssertionError, 'KEY_MISMATCH'):
            a.verify_bundle({**bundle, 'private_key': 'different-synthetic-key'})
        self.assertEqual(a.verify_bundle(bundle), {'credential_matches_source': True})

    def test_api_read_verification_uses_only_get_requests(self):
        a.prepare()
        a.install(self.payload)
        methods = []
        def fake_run(_args, **kwargs):
            from types import SimpleNamespace
            lines = kwargs['input'].splitlines()
            url = json.loads(lines[0].split(' = ', 1)[1])
            methods.append(json.loads(lines[1].split(' = ', 1)[1]))
            body, status = {}, 200
            if url.endswith('/user'):
                body = {'login': a.ACCOUNT, 'is_admin': False}
            elif url.endswith('/repos/jeremiealcaraz/mimirelation'):
                body = {'permissions': {'admin': False, 'push': True}}
            elif '/issues?' in url:
                body = []
            elif url.endswith('/repos/jeremiealcaraz/infra'):
                status = 404
            elif '/admin/users?' in url:
                status = 403
            else:
                self.fail('unexpected API route')
            return SimpleNamespace(returncode=0, stdout=json.dumps(body) + '\n' + str(status))
        with patch.object(a.subprocess, 'run', side_effect=fake_run):
            result = a.check_api()
        self.assertEqual(methods, ['GET'] * 4)
        self.assertIsNone(result['repository_write_scope_denied'])

    def test_refuses_existing_credential_and_git_configuration(self):
        a.prepare()
        subprocess.run(['git', '-C', str(a.CHECKOUT), 'config', 'core.sshCommand', 'existing-command'], check=True)
        with self.assertRaisesRegex(AssertionError, 'EXISTING_SSH_COMMAND_REFUSED'):
            a.install(self.payload)
        self.assertFalse((a.STATE / 'tea.json').exists())
        with self.assertRaisesRegex(AssertionError, 'KEY_ALREADY_EXISTS'):
            a.prepare()

    def test_wrong_account_scope_and_token_rejected(self):
        a.prepare()
        for change in [{'account': 'admin'}, {'scopes': ['all']}, {'api_token': 'bad\nvalue'}]:
            with self.assertRaises(AssertionError):
                a.install({**self.payload, **change})
        self.assertFalse((a.STATE / 'tea.json').exists())

    def test_symlink_and_open_permissions_refused(self):
        a.prepare()
        key = a.STATE / a.KEY
        key.chmod(0o644)
        with self.assertRaisesRegex(AssertionError, 'UNSAFE_PERMISSIONS'):
            a.export_bundle()
        key.chmod(0o600)
        key.rename(self.root / 'elsewhere')
        key.symlink_to(self.root / 'elsewhere')
        with self.assertRaisesRegex(AssertionError, 'SYMLINK_REFUSED'):
            a.export_bundle()

    def test_attach_needs_neither_git_connectivity_nor_mac_agent(self):
        s = importlib.util.spec_from_file_location('manage879', SOURCE.parent / 'manage.py')
        manager = importlib.util.module_from_spec(s)
        s.loader.exec_module(manager)
        with patch.object(manager, 'run') as run, patch.object(manager, 'require_local_agent', side_effect=AssertionError('MAC_AGENT_USED')), patch.object(manager, 'text', side_effect=AssertionError('REMOTE_GIT_PROBE_USED')), contextlib.redirect_stdout(io.StringIO()):
            manager.tunnel()
        run.assert_called_once_with(['tuios', 'hosts', 'test', 'jasmine'], capture_output=True)

    def test_cli_failure_never_echoes_secret_input(self):
        marker = 'synthetic-secret-not-for-output'
        r = subprocess.run(['python3', str(SOURCE), 'install'], input=json.dumps({'api_token': marker}), capture_output=True, text=True)
        self.assertNotEqual(r.returncode, 0)
        self.assertNotIn(marker, r.stdout + r.stderr)
        self.assertIn('GITEA_ACCESS_FAILED', r.stderr)


if __name__ == '__main__':
    unittest.main()
