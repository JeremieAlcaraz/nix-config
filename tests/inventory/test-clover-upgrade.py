#!/usr/bin/env python3
"""Offline safety fixtures; never contact Clover or execute the candidate."""
import hashlib
import importlib.util
import io
import json
from pathlib import Path
import subprocess
import tarfile
import tempfile
import unittest

REPO = Path(__file__).resolve().parents[2]
SCRIPT = REPO / 'hosts/clover/scripts/upgrade-cliproxyapi.py'
spec = importlib.util.spec_from_file_location('upgrade', SCRIPT)
upgrade = importlib.util.module_from_spec(spec)
spec.loader.exec_module(upgrade)


class UpgradeTests(unittest.TestCase):
    def test_private_candidate_never_points_at_production_auth_or_listener(self):
        text = 'host: "127.0.0.1"\nport: 9768\nauth-dir: "/var/lib/cliproxyapi/auth"\napi-keys:\n  - "fictional-key"\nremote-management:\n  secret-key: "fictional-management"\nlogging-to-file: true\n'
        result = upgrade.candidate_config(text, Path('/var/tmp/probe/auth'))
        self.assertIn('port: 19768', result)
        self.assertIn('auth-dir: "/var/tmp/probe/auth"', result)
        self.assertNotIn('fictional-key', result)
        self.assertIn('clover-private-upgrade-probe', result)
        self.assertIn('logging-to-file: false', result)
        self.assertIn('fictional-management', result)
        self.assertIn('fictional-key', text)

    def test_missing_duplicate_or_v8_config_refuses(self):
        for text in ['port: 9768\n', 'host: a\nhost: b\nport: 9768\nauth-dir: a\napi-keys: []\n', 'server:\n  port: 9768\n']:
            with self.assertRaises(AssertionError):
                upgrade.candidate_config(text, Path('/var/tmp/probe/auth'))

    def test_only_the_generated_server_id_may_be_added(self):
        original = 'host: "0.0.0.0"\nport: 9768\nauth-dir: a\napi-keys: []\n'
        added = original + 'server:\n  server-id: 01234567-89ab-cdef-0123-456789abcdef\n'
        self.assertTrue(upgrade.config_unchanged(original, original))
        self.assertTrue(upgrade.config_unchanged(original, added))
        self.assertFalse(upgrade.config_unchanged(original, added + '  port: 1\n'))
        self.assertFalse(upgrade.config_unchanged(original, added.replace('9768', '9769')))
        self.assertIn('port: 19768', upgrade.candidate_config(added, Path('/var/tmp/probe/auth')))

    def test_extract_only_one_plain_binary(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            for kind in ['regular', 'symlink', 'duplicate', 'traversal']:
                archive = root / (kind + '.tar.gz')
                with tarfile.open(archive, 'w:gz') as tar:
                    item = tarfile.TarInfo('cli-proxy-api' if kind != 'traversal' else '../cli-proxy-api')
                    if kind == 'symlink':
                        item.type = tarfile.SYMTYPE
                        item.linkname = '/etc/passwd'
                        tar.addfile(item)
                    else:
                        item.size = 4
                        tar.addfile(item, io.BytesIO(b'fake'))
                        if kind == 'duplicate':
                            tar.addfile(item, io.BytesIO(b'fake'))
                target = root / kind
                if kind == 'regular':
                    upgrade.extract_binary(archive, target)
                    self.assertEqual(target.read_bytes(), b'fake')
                else:
                    with self.assertRaises(AssertionError):
                        upgrade.extract_binary(archive, target)
                    self.assertFalse(target.exists())

    def test_restore_manifest_checks_content_and_traversal(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            (root / 'auth').mkdir()
            (root / 'config.yaml').write_text('fictional: true\n')
            (root / 'auth/fixture.json').write_text('{"fictional":true}')
            entries = [{'path': str(p.relative_to(root)), 'size_bytes': p.stat().st_size, 'sha256': hashlib.sha256(p.read_bytes()).hexdigest(), 'kind': 'json-auth' if p.suffix == '.json' else 'config'} for p in [root / 'config.yaml', root / 'auth/fixture.json']]
            manifest = {'format': 1, 'excluded': ['auth/logs'], 'file_count': 2, 'entries': entries}
            (root / 'manifest.json').write_text(json.dumps(manifest))
            self.assertEqual(upgrade.validate_restore(root), 1)
            (root / 'config.yaml').write_text('altered')
            with self.assertRaises(AssertionError):
                upgrade.validate_restore(root)
            entries[0]['path'] = '../outside'
            (root / 'manifest.json').write_text(json.dumps(manifest))
            with self.assertRaises(AssertionError):
                upgrade.validate_restore(root)

    def test_default_plan_and_missing_confirmation_never_open_ssh(self):
        wrapper = REPO / 'hosts/clover/scripts/upgrade-cliproxyapi.sh'
        plan = subprocess.run(['bash', str(wrapper)], capture_output=True, text=True, check=True)
        self.assertFalse(json.loads(plan.stdout)['remote_changes'])
        denied = subprocess.run(['bash', str(wrapper), 'apply'], capture_output=True, text=True)
        self.assertEqual(denied.returncode, 2)
        self.assertIn('explicit confirmation', denied.stderr)


if __name__ == '__main__':
    unittest.main()
