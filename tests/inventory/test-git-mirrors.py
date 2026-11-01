#!/usr/bin/env python3
"""Offline Git fixtures: multi-mirror refresh, pruning, failure isolation and timeout."""
import importlib.util
from pathlib import Path
import signal
import subprocess
import tempfile
import unittest
from unittest.mock import patch, Mock

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location('git_mirrors', ROOT / 'hosts/marigold/services/git-mirrors/sync.py')
mirror = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mirror)


class Mirrors(unittest.TestCase):
    def git(self, *args):
        return subprocess.run(['git', '-c', 'core.hooksPath=/dev/null', *map(str, args)],
                              capture_output=True, text=True, check=True).stdout.strip()

    def setup_source(self, path):
        self.git('-c', 'init.templateDir=', 'init', '-b', 'main', path)
        self.git('-C', path, 'config', 'user.name', 'Fixture')
        self.git('-C', path, 'config', 'user.email', 'fixture@example.invalid')
        (path / 'file').write_text('before')
        self.git('-C', path, 'add', '.')
        self.git('-C', path, 'commit', '-m', 'before')
        return path

    def test_two_mirrors_update_and_prune_without_restic_or_hooks(self):
        with tempfile.TemporaryDirectory() as directory:
            temp = Path(directory)
            source = self.setup_source(temp / 'source')
            self.git('-C', source, 'branch', 'deleted-later')
            root = temp / 'mirrors'; root.mkdir()
            destinations = [root / 'owner/first.git', root / 'second with spaces.git']
            for path in destinations:
                path.parent.mkdir(exist_ok=True)
                self.git('clone', '--mirror', '--no-hardlinks', source, path)
            outside = temp / 'outside.git'
            self.git('clone', '--mirror', '--no-hardlinks', source, outside)
            (root / 'symlink.git').symlink_to(outside, target_is_directory=True)
            self.git('-C', source, 'branch', '-D', 'deleted-later')
            (source / 'file').write_text('after')
            self.git('-C', source, 'commit', '-am', 'after')
            marker = temp / 'unexpected-hook'
            for path in destinations:
                hook = path / 'hooks/reference-transaction'
                hook.write_text('#!/bin/sh\ntouch "' + str(marker) + '"\n')
                hook.chmod(0o700)
            with patch.dict('os.environ', {'PATH': '/usr/bin:/bin:/opt/homebrew/bin'}):
                result = mirror.sync_all(root)
            self.assertTrue(result['ok'])
            self.assertEqual(len(result['mirrors']), 2)
            self.assertFalse(marker.exists())
            for path in destinations:
                self.assertEqual(self.git('--git-dir=' + str(path), 'rev-parse', 'main'), self.git('-C', source, 'rev-parse', 'HEAD'))
                self.assertNotIn('deleted-later', self.git('--git-dir=' + str(path), 'for-each-ref'))
                self.assertEqual(self.git('--git-dir=' + str(path), 'remote', 'get-url', '--push', 'origin'), 'disabled://read-only-mirror')
            self.assertIn('deleted-later', self.git('--git-dir=' + str(outside), 'for-each-ref'))

    def test_bad_mirror_does_not_block_later_mirror(self):
        with tempfile.TemporaryDirectory() as directory:
            temp = Path(directory)
            source = self.setup_source(temp / 'source')
            root = temp / 'mirrors'; root.mkdir()
            (root / 'a-broken.git').mkdir()
            self.git('clone', '--mirror', source, root / 'b-partial.git')
            self.git('--git-dir=' + str(root / 'b-partial.git'), 'config', 'remote.origin.promisor', 'true')
            self.git('clone', '--mirror', source, root / 'z-good.git')
            result = mirror.sync_all(root)
            self.assertFalse(result['ok'])
            self.assertEqual([r['status'] for r in result['mirrors']], ['failed', 'failed', 'ok'])
            self.assertEqual(result['mirrors'][1]['error'], 'partial-clone')

    def test_timeout_kills_the_process_group(self):
        process = Mock(pid=12345)
        process.communicate.side_effect = [subprocess.TimeoutExpired('git', 1), ('', '')]
        with patch.object(mirror.subprocess, 'Popen', return_value=process), patch.object(mirror, 'environment', return_value={}), patch.object(mirror.os, 'killpg') as kill:
            with self.assertRaisesRegex(mirror.GitFailure, 'timeout'):
                mirror.git(Path('/fictional.git'), 'fetch', timeout=1)
            kill.assert_called_once_with(12345, signal.SIGKILL)


if __name__ == '__main__':
    unittest.main()
