#!/usr/bin/env python3
"""Refusal-path tests for the Node-only repair; no network or systemd calls."""
import importlib.util
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

SOURCE = Path(__file__).resolve().parents[2] / 'hosts/buttercup/services/mimibook/upgrade-node.py'
spec = importlib.util.spec_from_file_location('mimibook_node_upgrade', SOURCE)
job = importlib.util.module_from_spec(spec)
spec.loader.exec_module(job)


class NodeRepairTests(unittest.TestCase):
    def target(self):
        return {'NODE_VERSION': job.TARGET, 'NODE_LINUX_X64_SHA256': job.SHA256, 'PNPM_VERSION': '11.20.0'}

    def current(self):
        return {**self.target(), 'NODE_VERSION': '22.14.0', 'NODE_LINUX_X64_SHA256': 'old'}

    def test_refuses_unrelated_pin_change(self):
        with self.assertRaisesRegex(RuntimeError, 'unrelated_pin_drift'):
            job.validate_pins(self.current(), {**self.target(), 'PNPM_VERSION': 'different'})

    def test_refuses_unreviewed_archive_pin(self):
        with self.assertRaisesRegex(RuntimeError, 'unexpected_target_pin'):
            job.validate_pins(self.current(), {**self.target(), 'NODE_LINUX_X64_SHA256': '0' * 64})

    def test_existing_journal_forbids_replay_before_commands(self):
        with tempfile.TemporaryDirectory() as directory:
            journal = Path(directory) / 'receipt.json'
            journal.write_text('{}')
            with patch.object(job, 'JOURNAL', journal), patch.object(job.os, 'geteuid', return_value=0), patch.object(job, 'run') as run:
                with self.assertRaisesRegex(RuntimeError, 'journal_exists_status_only'):
                    job.apply()
                with patch.object(job.sys, 'argv', ['upgrade-node.py', 'apply']), patch.object(job.sys, 'stdout'):
                    self.assertEqual(job.main(), 1)
                self.assertEqual(journal.read_text(), '{}')
                run.assert_not_called()

    def test_bad_download_never_stops_service_or_changes_node(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            work = root / 'node-upgrade'
            work.mkdir()
            (root / 'node').mkdir()
            (root / 'node/unchanged').write_text('old-runtime')
            commands = []

            def run(*args, **kwargs):
                commands.append(args)
                if args[0] == 'hostname':
                    return 'buttercup'
                if args[0] == 'stat':
                    return 'root:mimibook:444'
                if args[0] == 'curl':
                    Path(args[-1]).write_bytes(b'corrupt archive')
                    return ''
                return 'v22.14.0'

            with patch.object(job, 'ROOT', root), patch.object(job, 'JOB', work), patch.object(job, 'JOURNAL', work / 'receipt.json'), \
                 patch.object(job.os, 'geteuid', return_value=0), patch.object(job, 'run', side_effect=run), \
                 patch.object(job, 'pins', side_effect=lambda path: self.target() if path.parent == work else self.current()), \
                 patch.object(job, 'health'), patch.object(job, 'active', side_effect=lambda unit: 'inactive' if unit == job.BACKUP else 'active'), \
                 patch.object(job, 'staged_checks') as checks:
                with self.assertRaisesRegex(RuntimeError, 'archive_checksum_mismatch'):
                    job.apply()
                checks.assert_not_called()
            self.assertFalse(any(args[0] == 'systemctl' for args in commands))
            self.assertEqual((root / 'node/unchanged').read_text(), 'old-runtime')
            self.assertFalse((root / ('node.before-' + job.TARGET)).exists())


if __name__ == '__main__':
    unittest.main()
