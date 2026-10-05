#!/usr/bin/env python3
import importlib.util
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location('notion', ROOT / 'hosts/hyacinth/scripts/notion-runtime.py')
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)
TOKEN = 'ntn_' + 'FAKE_TEST_ONLY_' * 4


class NotionTests(unittest.TestCase):
    def test_foreign_bytes_preserved_and_aliases_identical(self):
        original = '# comment\nCLOVER_API_KEY=fake\nOTHER="value" # comment\n'
        result = MODULE.render(original, TOKEN)
        self.assertTrue(result.startswith(original))
        self.assertEqual(result.count(TOKEN), 2)

    def test_duplicate_and_export_managed_keys_removed(self):
        result = MODULE.render('NOTION_API_KEY=old\nexport NOTION_API_TOKEN=old\nNOTION_API_KEY=stale\nX=x', TOKEN)
        self.assertEqual(result.count('NOTION_API_KEY='), 1)
        self.assertEqual(result.count('NOTION_API_TOKEN='), 1)
        self.assertIn('X=x\n', result)

    def test_no_key_interpolation(self):
        with self.assertRaises(ValueError):
            MODULE.validate('$NOTION_API_KEY')

    def test_invalid_token_shapes(self):
        for value in (None, '', 'secret_short', TOKEN+'\n', TOKEN+';touch /tmp/bad', TOKEN+'"'):
            with self.subTest(value_is_not_printed=True), self.assertRaises(ValueError):
                MODULE.validate(value)

    def test_multiline_foreign_value_refused_without_mutation(self):
        with self.assertRaises(ValueError):
            MODULE.render('FOREIGN="begin\nNOTION_API_KEY=not_an_assignment\nend"\n', TOKEN)

    def test_atomic_idempotent_permissions_previous_and_marker(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            env = home / '.env'
            env.write_text('CLOVER_API_KEY=fake\n')
            first = MODULE.apply(home, TOKEN, home / 'lock')
            before = env.stat().st_ino
            second = MODULE.apply(home, TOKEN, home / 'lock')
            self.assertTrue(first['changed'])
            self.assertFalse(second['changed'])
            self.assertFalse(first['restart_performed'])
            self.assertEqual(before, env.stat().st_ino)
            self.assertEqual(env.stat().st_mode & 0o777, 0o600)
            self.assertEqual((home / '.env.notion-previous').read_text(), 'CLOVER_API_KEY=fake\n')
            self.assertTrue((home / '.notion-managed').is_file())
            self.assertEqual([p for p in home.glob('.notion-*') if p.name != '.notion-managed'], [])

    def test_failure_keeps_original_and_cleans_candidate(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            env = home / '.env'
            env.write_text('OLD=unchanged\n')
            with patch.object(MODULE.os, 'replace', side_effect=OSError('fake error')):
                with self.assertRaises(OSError):
                    MODULE.atomic(env, 'fake replacement')
            self.assertEqual(env.read_text(), 'OLD=unchanged\n')
            self.assertEqual(list(home.glob('.notion-*')), [])

    def test_symlink_refused(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            other = home / 'other'
            other.write_text('X=x\n')
            (home / '.env').symlink_to(other)
            with self.assertRaises(ValueError):
                MODULE.apply(home, TOKEN, home / 'lock')
            self.assertEqual(other.read_text(), 'X=x\n')

    def test_dry_run_never_executes_ssh_or_sops(self):
        with tempfile.TemporaryDirectory() as tmp:
            for name in ('ssh', 'sops'):
                path = Path(tmp) / name
                path.write_text('#!/bin/sh\nexit 98\n'); path.chmod(0o700)
            result = subprocess.run(['bash', str(ROOT / 'hosts/hyacinth/scripts/notion-secrets.sh'), 'dry-run'],
                                    env={**os.environ, 'PATH':tmp+':'+os.environ['PATH']}, capture_output=True)
            self.assertEqual(result.returncode, 0)

    def test_sync_has_shared_lock_and_managed_marker_guard(self):
        text = (ROOT / 'hosts/hyacinth/scripts/sync-runtime.sh').read_text()
        self.assertIn('/run/lock/hermes-runtime-sync.lock', text)
        self.assertIn('.notion-managed', text)
        self.assertIn('use --source-only', text)

    def test_blind_import_preserves_foreign_secrets_without_secret_argv(self):
        import contextlib, io, json
        spec = importlib.util.spec_from_file_location('importer', ROOT / 'hosts/hyacinth/scripts/import-notion-secret.py')
        importer = importlib.util.module_from_spec(spec); spec.loader.exec_module(importer)
        fake_item = json.dumps({'fields':[{'id':'credential','type':'CONCEALED','value':TOKEN}]}).encode()
        fake_manifest = json.dumps({'backup':{'restic_password':'FAKE_RESTIC'}}).encode()
        def writer(command, **kwargs):
            self.assertNotIn(TOKEN, repr(command))
            source = Path(command[command.index('--source')+1])
            data = json.loads(source.read_text())
            self.assertEqual(data['backup']['restic_password'], 'FAKE_RESTIC')
            self.assertEqual(data['notion']['api_token'], TOKEN)
            self.assertEqual(source.stat().st_mode & 0o777, 0o600)
            return subprocess.CompletedProcess(command, 0)
        output = io.StringIO()
        with patch.dict(os.environ, {'TMUX':'fake-test-only'}), \
             patch.object(importer, 'capture', side_effect=[fake_item,fake_manifest]), \
             patch.object(importer.subprocess, 'run', side_effect=writer), contextlib.redirect_stdout(output):
            self.assertEqual(importer.main(), 0)
        self.assertNotIn(TOKEN, output.getvalue())

    def test_import_refuses_outside_tmux(self):
        result = subprocess.run(['python3', str(ROOT / 'hosts/hyacinth/scripts/import-notion-secret.py')],
                                env={k:v for k,v in os.environ.items() if k != 'TMUX'}, capture_output=True)
        self.assertEqual(result.returncode, 1)
        self.assertNotIn(TOKEN.encode(), result.stdout+result.stderr)


if __name__ == '__main__':
    unittest.main()
