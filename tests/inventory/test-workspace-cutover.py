#!/usr/bin/env python3
"""Offline tests for sensitive workspace backup boundaries and mirror retirement."""
import hashlib
import importlib.util
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
FILE = ROOT / 'hosts/jasmine/services/mimirelation-dev/backup/workspace-backup.py'
spec = importlib.util.spec_from_file_location('workspace_backup', FILE)
backup = importlib.util.module_from_spec(spec)
spec.loader.exec_module(backup)


class WorkspaceBackup(unittest.TestCase):
    def test_git_uncommitted_sessions_and_private_exclusions(self):
        with tempfile.TemporaryDirectory() as temp:
            prefix = Path(temp)
            sources = [Path('/repo'), Path('/sessions'), Path('/profile')]
            visible = ['repo/.git/HEAD', 'repo/tracked.txt', 'repo/uncommitted.txt',
                       'sessions/run.jsonl', 'profile/settings.json']
            excluded = ['repo/node_modules/package/index.js', 'repo/dist/app.js',
                        'repo/.env', 'repo/.env.local', 'repo/.env-folder/password',
                        'repo/secrets/token', 'repo/_secrets/token', 'repo/pb_data/data.db',
                        'repo/key.pem', 'profile/auth.json', 'profile/id_ed25519']
            for name in visible + excluded:
                path = prefix / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text('fixture')
            (prefix / 'repo/link').symlink_to('/outside/secret')
            with patch.object(backup, 'ROOTS', sources):
                graph = backup.manifest(prefix)
            self.assertEqual(set(graph), {'/' + s for s in visible} | {'/repo/link'})
            self.assertEqual(graph['/repo/tracked.txt'], hashlib.sha256(b'fixture').hexdigest())
            self.assertEqual(graph['/repo/link'], 'link:/outside/secret')

    def test_restoration_rejects_excluded_content_even_when_manifest_filters_it(self):
        with tempfile.TemporaryDirectory() as temp:
            prefix = Path(temp)
            profile = prefix / 'profile'
            profile.mkdir()
            with patch.object(backup, 'ROOTS', [Path('/profile')]):
                backup.verify_restored_exclusions(prefix)
                (profile / 'auth.json').write_text('fictional')
                with self.assertRaises(AssertionError):
                    backup.verify_restored_exclusions(prefix)


class RetirementGuard(unittest.TestCase):
    def guard(self, record=None):
        with tempfile.TemporaryDirectory() as temp:
            profile = Path(temp) / 'live-mirror.json'
            profile.write_text('{}')
            if record is not None:
                (profile.parent / 'retired.json').write_text(json.dumps(record))
            return subprocess.run(['/bin/bash', '-c',
                'source "$1"; LIVE_MIRROR_PROFILE="$2"; LIVE_MIRROR_ID=fixture; live_mirror_assert_active_profile',
                'test', str(ROOT / 'ops/mutagen/live-mirror/lib.sh'), str(profile)],
                capture_output=True, text=True)

    def test_active_profiles_preserve_existing_behavior(self):
        self.assertEqual(self.guard().returncode, 0)

    def test_retired_and_mismatched_declarations_fail_closed(self):
        for record in [{'state': 'retired', 'profile': 'fixture'},
                       {'state': 'retired', 'profile': 'other'},
                       {'state': 'active', 'profile': 'fixture'}]:
            with self.subTest(record=record):
                self.assertNotEqual(self.guard(record).returncode, 0)


if __name__ == '__main__':
    unittest.main()
