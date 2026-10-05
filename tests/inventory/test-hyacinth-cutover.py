#!/usr/bin/env python3
"""Offline compensation tests; Linux renameat2 itself is tested on CT113 separately."""
from contextlib import closing
import importlib.util
import json
from pathlib import Path
import sqlite3
import subprocess
import tempfile
import time
import unittest
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[2] / 'hosts/hyacinth/scripts/cutover-upgrade.py'


class CutoverTest(unittest.TestCase):
    def setUp(self):
        spec = importlib.util.spec_from_file_location('cutover', SCRIPT)
        self.module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.module)
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        root = Path(self.tmp.name).resolve()
        m = self.module
        m.SOURCE = root / 'source'
        m.RELEASE = root / 'release'
        m.RUNTIME = root / 'runtime'
        m.OLD_SOURCE = root / 'source.previous'
        m.OLD_RUNTIME = root / 'runtime.previous'
        m.STATE = root / 'operator' / 'cutover.json'
        for directory in (m.SOURCE, m.RELEASE, m.RUNTIME):
            directory.mkdir()
        (m.SOURCE / 'original').write_text('original source')
        (m.RUNTIME / '.env').write_text('synthetic credential')
        (m.RELEASE / '.infra-prepared.json').write_text(json.dumps({'candidate_sha': m.SHA, 'activated': False}))
        for name in ('state.db', 'kanban.db', 'verification_evidence.db', 'response_store.db'):
            with closing(sqlite3.connect(m.RUNTIME / name)) as db, db:
                db.execute('create table sessions(id text primary key)')
                db.execute("insert into sessions values ('synthetic-session')")
                db.execute('create table messages(id integer primary key,session_id text,role text,content text)')
                db.execute("insert into messages values(1,'synthetic-session','user','synthetic text')")
        self.original_inode = m.SOURCE.stat().st_ino
        self.runtime_inode = m.RUNTIME.stat().st_ino
        self.original_history = m.metrics(m.RUNTIME)
        self.backup_failure = False
        self.start_failure = False
        self.calls = []
        self.patches = [
            patch.object(m, 'properties', side_effect=lambda svc=m.SERVICE: {'MainPID': '106265', 'ActiveState': 'active'}
                         if svc == m.SERVICE else {'MainPID': '0', 'ActiveState': 'inactive'}),
            patch.object(m, 'package', side_effect=lambda path: '0.21.5' if path == m.RELEASE or path.is_symlink() else '0.17.0'),
            patch.object(m, 'policy', return_value={'auto_prune': False}),
            patch.object(m, 'runtime_status', return_value={'active_agents': 0}),
            patch.object(m, 'planned_stop', side_effect=lambda: self.calls.append('stop')),
            patch.object(m, 'run', side_effect=self.fake_run),
            patch.object(m, 'start_and_wait', side_effect=self.start),
            patch.object(m, 'exchange', side_effect=self.exchange),
            patch.object(subprocess, 'run', return_value=subprocess.CompletedProcess([], 0, stdout='inactive')),
        ]
        for mock in self.patches:
            mock.start()
            self.addCleanup(mock.stop)

    def fake_run(self, args, **kwargs):
        if args[:2] == ['systemctl', 'start'] and 'backup' in args[-1]:
            if self.backup_failure:
                raise RuntimeError('synthetic backup failure')
        if '--value' in args:
            return 'success'
        if args[0] == 'bash':
            from datetime import datetime, timezone
            return json.dumps([{'id': 'synthetic-snapshot', 'time': datetime.fromtimestamp(time.time() + 1, timezone.utc).isoformat()}])
        return ''

    def exchange(self, left, right):
        temporary = left.with_name(left.name + '.exchange-test')
        left.rename(temporary)
        right.rename(left)
        temporary.rename(right)

    def start(self, version):
        self.calls.append(version)
        if version == '0.21.5' and self.start_failure:
            raise RuntimeError('synthetic candidate failure')
        return {'MainPID': '200', 'ActiveState': 'active'}

    def test_activation_preserves_original_runtime_and_final_release(self):
        m = self.module
        m.activate(106265)
        self.assertEqual(m.SOURCE.resolve(), m.RELEASE)
        self.assertEqual(m.OLD_SOURCE.stat().st_ino, self.original_inode)
        self.assertEqual(m.OLD_RUNTIME.stat().st_ino, self.runtime_inode)
        self.assertEqual((m.OLD_RUNTIME / '.env').read_text(), 'synthetic credential')
        self.assertEqual(json.loads(m.STATE.read_text())['phase'], 'activated_pending_e2e')

    def test_start_failure_restores_original_paths_and_history(self):
        m = self.module
        self.start_failure = True
        with self.assertRaises(RuntimeError):
            m.activate(106265)
        self.assertFalse(m.SOURCE.is_symlink())
        self.assertEqual(m.SOURCE.stat().st_ino, self.original_inode)
        self.assertEqual(m.RUNTIME.stat().st_ino, self.runtime_inode)
        self.assertEqual(m.metrics(m.RUNTIME), self.original_history)
        self.assertEqual(self.calls[-1], '0.17.0')

    def test_backup_failure_never_exchanges_source_or_runtime(self):
        m = self.module
        self.backup_failure = True
        with self.assertRaises(RuntimeError):
            m.activate(106265)
        self.assertEqual(m.SOURCE.stat().st_ino, self.original_inode)
        self.assertEqual(m.RUNTIME.stat().st_ino, self.runtime_inode)
        self.assertFalse(m.OLD_RUNTIME.exists())
        self.assertEqual(self.calls[-1], '0.17.0')

    def test_new_messages_are_allowed_but_original_mutations_are_not(self):
        m = self.module
        import shutil
        shutil.copytree(m.RUNTIME, m.OLD_RUNTIME)
        with closing(sqlite3.connect(m.RUNTIME / 'state.db')) as db, db:
            db.execute("insert into messages values(2,'synthetic-session','assistant','new traffic')")
        self.assertTrue(m.preserved_history(m.OLD_RUNTIME, m.RUNTIME))
        with closing(sqlite3.connect(m.RUNTIME / 'state.db')) as db, db:
            db.execute("update messages set content='changed' where id=1")
        self.assertFalse(m.preserved_history(m.OLD_RUNTIME, m.RUNTIME))


if __name__ == '__main__':
    unittest.main()
