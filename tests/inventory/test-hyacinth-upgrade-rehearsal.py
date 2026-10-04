#!/usr/bin/env python3
"""Offline rehearsal guardrails: preserve history, never migrate the input copy."""
import importlib.util
from pathlib import Path
import sqlite3
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / 'hosts/hyacinth/scripts/rehearse-database-upgrade.py'
spec = importlib.util.spec_from_file_location('rehearsal', SCRIPT)
rehearsal = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rehearsal)


class RehearsalTests(unittest.TestCase):
    def test_history_digest_detects_content_change(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / 'state.db'
            connection = sqlite3.connect(path)
            connection.executescript('''
                CREATE TABLE sessions(id TEXT PRIMARY KEY);
                CREATE TABLE messages(id INTEGER, session_id TEXT, role TEXT, content TEXT);
                CREATE TABLE schema_version(version INTEGER);
                INSERT INTO sessions VALUES ('fixture-session');
                INSERT INTO messages VALUES (1, 'fixture-session', 'user', 'fixture-message');
                INSERT INTO schema_version VALUES (16);
            ''')
            connection.commit()
            before = rehearsal.metrics(path)
            connection.execute("UPDATE messages SET content = 'altered'")
            connection.commit()
            connection.close()
            after = rehearsal.metrics(path)
            self.assertEqual(before['messages'], after['messages'])
            self.assertNotEqual(before['transcript_sha256'], after['transcript_sha256'])

    def test_input_snapshots_remain_unchanged(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            snapshot = root / 'snapshot'
            snapshot.mkdir()
            connection = sqlite3.connect(snapshot / 'state.db')
            connection.executescript('''
                CREATE TABLE sessions(id TEXT PRIMARY KEY);
                CREATE TABLE messages(id INTEGER, session_id TEXT, role TEXT, content TEXT);
                CREATE TABLE schema_version(version INTEGER);
                INSERT INTO sessions VALUES ('fixture-session');
                INSERT INTO messages VALUES (1, 'fixture-session', 'user', 'fixture-message');
                INSERT INTO schema_version VALUES (16);
            ''')
            connection.commit()
            connection.close()
            for name in rehearsal.DATABASES[1:]:
                sqlite3.connect(snapshot / name).close()
            baseline = root / 'baseline'
            target = root / 'target'
            for tree, version in ((baseline, 16), (target, 30)):
                tree.mkdir()
                (tree / 'hermes_state.py').write_text(f'''
import sqlite3
class SessionDB:
    def __init__(self, path):
        self.db = sqlite3.connect(path)
        self.db.execute('UPDATE schema_version SET version={version}')
        self.db.commit()
    def close(self):
        self.db.close()
''')
            original = {name: (snapshot / name).read_bytes() for name in rehearsal.DATABASES}
            result = subprocess.run([sys.executable, str(SCRIPT), '--snapshot-dir', str(snapshot),
                                     '--source', str(target), '--baseline-source', str(baseline),
                                     '--python', sys.executable], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('"schema_version": 30', result.stdout)
            self.assertEqual(original, {name: (snapshot / name).read_bytes() for name in rehearsal.DATABASES})

    def test_linux_job_never_invokes_gateway(self):
        job = (ROOT / 'hosts/hyacinth/scripts/rehearse-upgrade-linux.sh').read_text()
        for command in ('gateway run', 'systemctl restart', 'systemctl stop', 'hermes update', 'apt install'):
            self.assertNotIn(command, job)
        self.assertIn('-p MemoryMax=512M -p CPUQuota=50%', job)
        self.assertIn('--baseline-python /root/c/hermes-agent/venv/bin/python', job)
        self.assertIn('rm -rf "$ROOT/restored"', job)


if __name__ == '__main__':
    unittest.main()
