#!/usr/bin/env python3
"""Fictional mocked cutover tests; never contact a host/download or touch real data."""
import base64
import hashlib
import importlib.util
import io
import json
from pathlib import Path
import tarfile
import tempfile
import types
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('node_rollout', ROOT / 'node-rollout-98.py')
job = importlib.util.module_from_spec(spec)
spec.loader.exec_module(job)

class Refused(Exception):
    pass

def require(value, code):
    if not value:
        raise Refused(code)

class Tests(unittest.TestCase):
    def test_import_and_helper_pin(self):
        self.assertEqual(hashlib.sha256((ROOT / 'actions-rollout-98.py').read_bytes()).hexdigest(), job.HELPER_SHA)
        with self.assertRaises(ValueError):
            job.initialize({'helper': base64.b64encode(b'raise Exception()').decode()})

    def test_official_style_links_and_unsafe_archives(self):
        job.H = types.SimpleNamespace(require=require)
        def archive(names):
            stream = io.BytesIO()
            with tarfile.open(fileobj=stream, mode='w') as tar:
                for name, link in names:
                    m = tarfile.TarInfo(name)
                    m.mode = 0o777 if link else 0o755
                    if link:
                        m.type = tarfile.SYMTYPE
                        m.linkname = link
                    tar.addfile(m)
            stream.seek(0)
            return tarfile.open(fileobj=stream)
        with archive([(job.TOP + '/bin/npm', '../lib/node_modules/npm/bin/npm-cli.js')]) as a:
            self.assertEqual(len(job.safe_members(a)), 1)
        for names in ([('../escape', None)], [(job.TOP + '/bin/npm', '/etc/passwd')],
                      [(job.TOP + '/bin/npm', '../../../etc/passwd')],
                      [(job.TOP + '/lib/link', '../bin'), (job.TOP + '/lib/link/child', None)],
                      [(job.TOP + '/x', None), (job.TOP + '/x', None)]):
            with archive(names) as a, self.assertRaises(Refused):
                job.safe_members(a)

    def fixture(self, root):
        install, staged, previous = (root / name for name in ('node', 'staged', 'previous'))
        install.mkdir(); (install / 'old').write_text('fictional old node')
        staged.mkdir(); (staged / 'new').write_text('fictional new node')
        calls = []
        states = {'app': 'active', 'timer': 'active', 'backup': 'inactive'}
        def ctl(action, unit):
            calls.append((action, unit))
            states[unit] = 'inactive' if action == 'stop' else 'active'
        def run(args, label, **kwargs):
            calls.append(label)
            return json.dumps({'ok': True, 'sha256': 'a'*64})
        helper = types.SimpleNamespace(Refused=Refused, require=require, UNIT='app', TIMER='timer', BACKUP='backup',
            NODE=str(install / 'bin/node'), PB='fictional-pb', DATA=root / 'fictional-data',
            prepare_work=lambda: None, receipt=lambda doc: calls.append(('receipt', doc['status'])),
            state=lambda unit: states[unit], ctl=ctl, fingerprints=lambda: {'fictional': 'unchanged'},
            capture=lambda: root / 'source', no_writer=lambda: calls.append('no_writer'),
            verify_source=lambda: calls.append('verify_source'), run=run,
            contain=lambda: {'applicationInactive': True, 'backupTimerInactive': True, 'writersAndListenersAbsent': True, 'verifiedClosed': True},
            chown_tree=lambda *a: None, pwd=types.SimpleNamespace(getpwnam=lambda name: None),
            new_file=lambda path, text: path.write_text(text))
        return helper, install, staged, previous, calls

    def run_fixture(self, failure=None):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            helper, install, staged, previous, calls = self.fixture(root)
            def run(args, label, **kwargs):
                calls.append(label)
                if label == failure:
                    raise Refused('fictional_failure')
                return json.dumps({'ok': label != 'isolated_restore' or failure != 'restore_false', 'sha256': 'a'*64})
            helper.run = run
            def stage():
                calls.append('stage')
                if failure == 'stage':
                    raise Refused('fictional_download_failure')
                return 'new'
            def tree(p):
                return 'old' if (p / 'old').exists() else 'new'
            original_rename = Path.rename
            def rename(p, target):
                calls.append(('rename', p.name))
                if failure == 'second_rename' and p == staged:
                    raise OSError('fictional crash boundary')
                return original_rename(p, target)
            with patch.object(job, 'H', helper), patch.object(job, 'WORK', root), \
                 patch.object(job, 'INSTALL', install), patch.object(job, 'STAGED', staged), patch.object(job, 'PREVIOUS', previous), \
                 patch.object(job, 'preflight', return_value='v22.14.0'), patch.object(job, 'config_proof', return_value={'fake': 'same'}), \
                 patch.object(job, 'tree_proof', side_effect=tree), patch.object(job, 'version', return_value='v22.23.3'), \
                 patch.object(job, 'stage', side_effect=stage), patch.object(job, 'profile'), patch.object(job, 'installed_sources'), \
                 patch.object(job, 'internal_checks', return_value={'health': True}), patch.object(Path, 'rename', new=rename):
                result = job.activate('fictional@example.invalid')
            if failure in ('isolated_restore', 'restore_false'):
                self.assertTrue((install / 'old').exists())
                self.assertFalse(previous.exists())
            if failure == 'second_rename':
                self.assertFalse(install.exists())
                self.assertTrue((previous / 'old').exists())
                self.assertTrue(staged.exists())
            return result, calls

    def test_snapshot_restore_before_rename_and_restart(self):
        result, calls = self.run_fixture()
        self.assertEqual(result['status'], 'node_started_pending_browser')
        self.assertLess(calls.index('isolated_restore'), calls.index(('rename', 'node')))
        self.assertLess(calls.index(('rename', 'staged')), calls.index(('start', 'app')))
        self.assertNotIn(('start', 'timer'), calls)

    def test_restore_failure_never_swaps_or_restarts(self):
        for failure in ('isolated_restore', 'restore_false'):
            result, calls = self.run_fixture(failure)
            self.assertEqual(result['status'], 'failed_held_closed')
            self.assertNotIn(('start', 'app'), calls)
            self.assertFalse(any(isinstance(c, tuple) and c[0] == 'rename' for c in calls))

    def test_download_failure_leaves_writers_running_and_proves_timer(self):
        result, calls = self.run_fixture('stage')
        self.assertEqual(result['status'], 'refused_before_writer_stop')
        self.assertFalse(result['applicationStopIssued'])
        self.assertNotIn(('stop', 'app'), calls)
        self.assertIn(('start', 'timer'), calls)

    def test_second_rename_failure_preserves_previous_without_replay(self):
        result, calls = self.run_fixture('second_rename')
        self.assertEqual(result['status'], 'failed_held_closed')
        self.assertNotIn(('start', 'app'), calls)
        self.assertEqual(sum(c == ('rename', 'staged') for c in calls), 1)

if __name__ == '__main__':
    unittest.main()
