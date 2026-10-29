#!/usr/bin/env python3
"""Synthetic recovery fixtures; no browser data or credentials."""
import importlib.util
import io
from pathlib import Path
import sqlite3
import tarfile
import tempfile
import unittest
from unittest.mock import patch
import time

SPEC=importlib.util.spec_from_file_location('recovery_point',Path(__file__).with_name('recovery-point.py'))
MODULE=importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)
PREP_SPEC=importlib.util.spec_from_file_location('prepare_recovery',Path(__file__).with_name('prepare-recovery.py'))
PREP=importlib.util.module_from_spec(PREP_SPEC)
PREP_SPEC.loader.exec_module(PREP)


class BrokerIdleTests(unittest.TestCase):
    def check(self, live=False, pending=False):
        with tempfile.TemporaryDirectory() as tmp:
            path=Path(tmp)/'broker.sqlite'
            db=sqlite3.connect(path)
            db.execute('create table leases (status text, expires_at_ms integer)')
            db.execute('create table cleanup_jobs (status text)')
            if live:
                db.execute('insert into leases values (?,?)',('active',int(time.time()*1000)+60000))
            if pending:
                db.execute('insert into cleanup_jobs values (?)',('pending',))
            db.commit(); db.close()
            with patch.object(PREP,'DB',path):
                PREP.assert_idle()

    def test_live_lease_blocks(self):
        with self.assertRaisesRegex(RuntimeError,'BROKER_NOT_IDLE'):
            self.check(live=True)

    def test_pending_cleanup_blocks(self):
        with self.assertRaisesRegex(RuntimeError,'BROKER_NOT_IDLE'):
            self.check(pending=True)

    def test_idle_broker_is_accepted(self):
        self.check()


class RecoveryTests(unittest.TestCase):
    def archive(self, root, extra=()):
        database=root/'fixture.sqlite'
        db=sqlite3.connect(database)
        db.execute('create table fixture (id integer)')
        db.commit(); db.close()
        archive=root/'fixture.tar.gz'
        records=[
            ('var/lib/browser-platform/profiles/scraping/Local State',b'{}'),
            ('var/lib/browser-platform/profiles/scraping/Default/Preferences',b'{}'),
            ('var/lib/browser-platform/.local/share/keyrings/test.keyring',b'synthetic'),
        ]
        with tarfile.open(archive,'w:gz') as tar:
            for name,data in records:
                info=tarfile.TarInfo(name); info.size=len(data)
                tar.addfile(info,io.BytesIO(data))
            tar.add(database,arcname='var/lib/browser-broker/browser-broker.sqlite')
            for info,data in extra:
                tar.addfile(info,io.BytesIO(data) if data is not None else None)
        return archive

    def test_valid_regular_data_and_sqlite_restore(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp); archive=self.archive(root)
            report=MODULE.checked_archive_restore(archive,root/'restore')
            self.assertEqual(report['sqlite_integrity'],'ok')
            self.assertEqual(report['regular_files'],4)

    def test_reject_path_traversal_before_extraction(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp); info=tarfile.TarInfo('../../escape'); info.size=1
            archive=self.archive(root,[(info,b'x')])
            with self.assertRaisesRegex(ValueError,'UNSAFE_ARCHIVE_MEMBER'):
                MODULE.checked_archive_restore(archive,root/'restore')
            self.assertFalse((root/'restore/var').exists())

    def test_native_host_link_is_recorded_without_materializing(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp); info=tarfile.TarInfo('var/lib/browser-platform/native-host')
            info.type=tarfile.SYMTYPE; info.linkname='/outside/staging'
            archive=self.archive(root,[(info,None)])
            report=MODULE.checked_archive_restore(archive,root/'restore')
            self.assertEqual(report['links_recorded'],1)
            self.assertFalse((root/'restore'/info.name).is_symlink())

    def test_duplicate_member_is_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            info=tarfile.TarInfo('var/lib/browser-platform/profiles/scraping/Local State')
            info.size=2
            archive=self.archive(root,[(info,b'{}')])
            with self.assertRaisesRegex(ValueError,'UNSAFE_ARCHIVE_MEMBER'):
                MODULE.checked_archive_restore(archive,root/'restore')


if __name__=='__main__':
    unittest.main()
