#!/usr/bin/env python3
"""Sauvegarde Beeper isolée et import Google avec identités fictives."""
from contextlib import closing
import importlib.util
import io
import json
import os
from pathlib import Path
import sqlite3
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]


def load(name, file):
    spec = importlib.util.spec_from_file_location(name, ROOT / file)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


B = load('beeper_backup', 'hosts/hyacinth/services/beeper-server/backup.py')
G = load('google_import', 'hosts/hyacinth/services/gogcli/import-pro.py')


class Backup(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name).resolve()
        self.source = self.root / 'source'
        self.source.mkdir()
        for name in B.ALLOWED:
            p = self.source / name
            if name.endswith('.json'):
                p.write_text('{}')
            else:
                p.mkdir()
        self.database = self.source / 'profiles/test.db'
        with closing(sqlite3.connect(self.database)) as connection:
            connection.execute('create table fixture(value text)')
            connection.execute('insert into fixture values ("fictional")')
            connection.commit()

    def test_staging_and_restored_copy_integrity(self):
        dest = self.root / 'stage'
        result = B.stage(self.source, dest)
        self.assertEqual(result['sqlite_checked'], 1)
        self.assertEqual(B.check(dest), result)
        self.assertEqual((self.source / 'config.json').read_text(), '{}')
        self.assertFalse((dest / 'apps').exists())

    def test_corruption_refused(self):
        dest = self.root / 'stage'
        B.stage(self.source, dest)
        (dest / 'profiles/test.db').write_bytes(b'corrupted')
        with self.assertRaises(ValueError):
            B.check(dest)

    def test_symlink_refused(self):
        (self.source / 'targets/link').symlink_to(self.database)
        with self.assertRaises(ValueError):
            B.stage(self.source, self.root / 'stage')

    def test_orphan_database_sidecar_refused(self):
        (self.source / 'profiles/orphan.db-wal').write_bytes(b'fictional')
        with self.assertRaises(ValueError):
            B.stage(self.source, self.root / 'stage')

    def test_sqlite_wal_is_included_in_normalized_snapshot(self):
        with closing(sqlite3.connect(self.database)) as connection:
            connection.execute('pragma journal_mode=wal')
            connection.execute('insert into fixture values ("in-wal")')
            connection.commit()
            dest = self.root / 'stage'
            B.stage(self.source, dest)
            self.assertFalse((dest / 'profiles/test.db-wal').exists())
            with closing(sqlite3.connect(dest / 'profiles/test.db')) as restored:
                self.assertEqual(restored.execute('select count(*) from fixture').fetchone()[0], 2)

    def fresh_home(self):
        home = self.root / 'home'
        (home / 'bin').mkdir(parents=True)
        (home / 'bin/beeper-server').write_text('fictional')
        (home / 'targets').mkdir()
        (home / 'targets/server.json').write_text('{"type": "server"}')
        (home / 'installations.json').write_text('{"local": true}')
        (home / 'profiles/server/server').mkdir(parents=True)
        return home

    def staged_with_auth(self):
        (self.source / 'targets/server.json').write_text('{"type": "server", "auth": {"accessToken": "fictional"}}')
        (self.source / 'profiles/server/server').mkdir(parents=True)
        self.database.rename(self.source / 'profiles/server/server/account.db')
        dest = self.root / 'stage'
        B.stage(self.source, dest)
        return dest

    def test_restore_into_fresh_home(self):
        dest, home = self.staged_with_auth(), self.fresh_home()
        uid, gid = os.getuid(), os.getgid()
        m = json.loads((dest / 'manifest.json').read_text())
        for record in m['files']:
            record['uid'], record['gid'] = uid, gid
        (dest / 'manifest.json').write_text(json.dumps(m))
        self.assertEqual(B.restore(dest, home)['restored'], 3)
        self.assertIn('auth', json.loads((home / 'targets/server.json').read_text()))
        self.assertEqual((home / 'installations.json').read_text(), '{"local": true}')
        with closing(sqlite3.connect(home / 'profiles/server/server/account.db')) as restored:
            self.assertEqual(restored.execute('select count(*) from fixture').fetchone()[0], 1)
        self.assertFalse(list(home.rglob('.restore-*')))

    def test_restore_refuses_existing_profile(self):
        dest, home = self.staged_with_auth(), self.fresh_home()
        (home / 'profiles/server/server/account.db').write_text('live')
        with self.assertRaises(ValueError):
            B.restore(dest, home)
        self.assertEqual((home / 'profiles/server/server/account.db').read_text(), 'live')

    def test_restore_refuses_logged_in_target(self):
        dest, home = self.staged_with_auth(), self.fresh_home()
        (home / 'targets/server.json').write_text('{"auth": {}}')
        with self.assertRaises(ValueError):
            B.restore(dest, home)

    def test_manifest_escape_refused(self):
        dest = self.root / 'stage'
        B.stage(self.source, dest)
        m = json.loads((dest / 'manifest.json').read_text())
        m['files'][0]['path'] = '../outside'
        (dest / 'manifest.json').write_text(json.dumps(m))
        with self.assertRaises(ValueError):
            B.check(dest)


class Google(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.profile = Path(self.temp.name)
        self.profile.chmod(0o700)
        self.payload = {'recovery': {'token': {'email': 'you@example.com', 'client': 'default', 'refresh_token': 'fictional-token'}, 'oauth_client': {'client_id': 'fictional-id', 'client_secret': 'fictional-secret'}}, 'password': 'fictional-password-long', 'client': {'installed': {'client_id': 'fictional-id', 'client_secret': 'fictional-secret'}}}

    def execute(self):
        with patch.object(G, 'PROFILE', self.profile), patch.object(G.os, 'geteuid', return_value=0), patch.object(G.os, 'uname') as uname, patch.object(G.sys, 'stdin', io.StringIO(json.dumps(self.payload))), patch.object(G, 'call') as call, patch('sys.stdout', new_callable=io.StringIO) as stdout:
            uname.return_value.nodename = 'hyacinth'
            # Import idempotent vérifie le propriétaire réel sur le poste de test.
            with patch.object(G, 'private_file', side_effect=lambda path: self.assertEqual(path.stat().st_mode & 0o777, 0o600)):
                result = G.main()
            return result, stdout.getvalue(), call.call_count

    def test_import_and_second_pass(self):
        self.assertEqual(self.execute()[0], 0)
        self.assertFalse(list(self.profile.glob('.import-*')))
        result, output, calls = self.execute()
        self.assertEqual(result, 0)
        self.assertIn('unchanged', output)
        self.assertEqual(calls, 0)
        self.assertNotIn('fictional-token', output)

    def test_recovery_metadata_without_client_secret(self):
        del self.payload['recovery']['oauth_client']['client_secret']
        self.assertEqual(self.execute()[0], 0)

    def test_different_oauth_client_refused_without_files(self):
        self.payload['client']['installed']['client_id'] = 'other-fictional-id'
        self.assertEqual(self.execute()[0], 2)
        self.assertEqual(list(self.profile.iterdir()), [])

    def test_conflicting_recovery_secret_refused_without_files(self):
        self.payload['recovery']['oauth_client']['client_secret'] = 'conflicting-fictional-secret'
        self.assertEqual(self.execute()[0], 2)
        self.assertEqual(list(self.profile.iterdir()), [])

    def test_wrong_account_refused_without_files(self):
        self.payload['recovery']['token']['email'] = 'wrong@example.invalid'
        self.assertEqual(self.execute()[0], 2)
        self.assertEqual(list(self.profile.iterdir()), [])

    def test_existing_credentials_never_overwritten(self):
        p = self.profile / 'keyring-password'
        p.write_text('preserve')
        self.assertEqual(self.execute()[0], 2)
        self.assertEqual(p.read_text(), 'preserve')

    def test_changed_bundle_refused(self):
        self.execute()
        self.payload['password'] = 'different-fictional-password'
        self.assertEqual(self.execute()[0], 2)


if __name__ == '__main__':
    unittest.main()
