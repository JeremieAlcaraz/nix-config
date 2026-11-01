#!/usr/bin/env python3
"""Offline destructive-ref and source-guard regression tests for infra#858."""
import importlib.util
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]


def load(name, relative):
    spec = importlib.util.spec_from_file_location(name, ROOT / relative)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


mirror = load('mirror858', 'hosts/marigold/services/mimirelation-git-mirror/manage.py')
migration = load('migration858', 'hosts/jasmine/services/mimirelation-dev/harmonize/manage.py')


class MirrorProtection(unittest.TestCase):
    def git(self, *args):
        return subprocess.run(['git', *map(str, args)], check=True, capture_output=True, text=True).stdout.strip()

    def test_deleted_ref_is_backed_up_before_fetch_and_push_is_disabled(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            source, dest, state = root / 'source', root / 'mirror.git', root / 'state'
            source.mkdir()
            state.mkdir()
            self.git('init', '-b', 'main', source)
            self.git('-C', source, 'config', 'user.name', 'Fixture')
            self.git('-C', source, 'config', 'user.email', 'fixture@example.invalid')
            (source / 'package.json').write_text('{}')
            self.git('-C', source, 'add', '.')
            self.git('-C', source, 'commit', '-m', 'fixture')
            self.git('-C', source, 'branch', 'keep-before-prune')
            password = root / 'fictional-password-reference'
            password.touch()
            observed = []
            def snapshot():
                observed.append(mirror.refs())
                return str(len(observed)).zfill(8)
            with patch.multiple(mirror, REMOTE=str(source), DEST=dest, LEGACY_DEST=root / 'legacy.git', STATE=state, PASSWORD=password), patch.object(mirror, 'snapshot', snapshot):
                mirror.sync()
                self.git('-C', source, 'branch', '-D', 'keep-before-prune')
                mirror.sync()
                self.assertIn('refs/heads/keep-before-prune', observed[1])
                self.assertNotIn('refs/heads/keep-before-prune', observed[2])
                self.assertEqual(mirror.git('remote', 'get-url', '--push', 'origin'), 'disabled://read-only-mirror')
                self.assertFalse((dest / 'node_modules').exists())
                self.assertEqual(mirror.verify()['refs'], 1)
                (dest / 'shallow').write_text(self.git('-C', source, 'rev-parse', 'HEAD') + '\n')
                with self.assertRaises(AssertionError):
                    mirror.verify()

    def test_legacy_mirror_refuses_an_implicit_second_clone(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            legacy = root / 'legacy.git'
            legacy.mkdir()
            password = root / 'password-reference'
            password.touch()
            with patch.multiple(mirror, DEST=root / 'new.git', LEGACY_DEST=legacy, PASSWORD=password), patch.object(mirror, 'run') as run:
                with self.assertRaisesRegex(AssertionError, 'relocate it explicitly'):
                    mirror.sync()
                run.assert_not_called()

    def test_restore_accepts_a_snapshot_from_the_previous_location(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            source, dest, state = root / 'source', root / 'mirror.git', root / 'state'
            source.mkdir()
            state.mkdir()
            legacy = root / 'old-location/mirror.git'
            self.git('init', '-b', 'main', source)
            self.git('-C', source, 'config', 'user.name', 'Fixture')
            self.git('-C', source, 'config', 'user.email', 'fixture@example.invalid')
            (source / 'package.json').write_text('{}')
            self.git('-C', source, 'add', '.')
            self.git('-C', source, 'commit', '-m', 'fixture')
            self.git('clone', '--mirror', '--no-hardlinks', source, dest)
            original_run = mirror.run
            def run(args, **kwargs):
                if args[0] == 'restic':
                    restored = Path(args[args.index('--target') + 1]) / str(legacy).lstrip('/')
                    restored.parent.mkdir(parents=True)
                    shutil.copytree(dest, restored, symlinks=True)
                    return ''
                return original_run(args, **kwargs)
            with patch.multiple(mirror, DEST=dest, LEGACY_DEST=legacy, STATE=state), patch.object(mirror, 'run', run):
                proof = mirror.restore('a' * 64)
                self.assertTrue(proof['independentCheckout'])
                self.assertEqual(proof['snapshotSourcePath'], str(legacy))

    def test_wrong_origin_refuses_before_snapshot_or_fetch(self):
        with tempfile.TemporaryDirectory() as temporary:
            path = Path(temporary)
            with patch.multiple(mirror, DEST=path, PASSWORD=path), patch.object(mirror, 'git', return_value='wrong-origin'), patch.object(mirror, 'snapshot') as snapshot:
                # Supply an existing ordinary file only as the password reference.
                password = path / 'password-reference'
                password.touch()
                with patch.object(mirror, 'PASSWORD', password), self.assertRaises(AssertionError):
                    mirror.sync()
                snapshot.assert_not_called()


class MigrationGuard(unittest.TestCase):
    def test_payload_hash_covers_modes_and_canonical_security_paths(self):
        payload = migration.payload()
        self.assertEqual(len(payload['sha256']), 64)
        dropin = payload['files']['/etc/systemd/system/mimirelation.service.d/90-remote-git-workspace.conf']['content']
        self.assertIn('InaccessiblePaths=/srv/mimirelation-dev/mimirelation/.git', dropin)
        self.assertIn('WorkingDirectory=/srv/mimirelation-dev/mimirelation', dropin)
        self.assertNotIn('/srv/jasmine-pi-dev', dropin)
        self.assertEqual(payload['files']['/srv/mimirelation-dev/launch.sh']['mode'], 0o700)

    def test_apply_without_exact_pin_never_contacts_remote(self):
        with patch('sys.argv', ['manage.py', 'apply']), patch.object(migration, 'remote') as remote:
            with self.assertRaises(AssertionError):
                migration.main()
            remote.assert_not_called()


if __name__ == '__main__':
    unittest.main()
