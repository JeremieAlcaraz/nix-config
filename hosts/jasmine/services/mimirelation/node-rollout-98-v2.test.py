#!/usr/bin/env python3
"""Fictional compatibility/extraction tests; no host or original attempt effects."""
import hashlib
import importlib.util
import io
import json
import os
from pathlib import Path
import tarfile
import tempfile
import types
import unittest
from unittest.mock import patch
ROOT = Path(__file__).resolve().parent

def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module

v2 = load('node_v2', ROOT / 'node-rollout-98-v2.py')
original = load('node_v1', ROOT / 'node-rollout-98.py')
class Refused(Exception):
    pass

def require(value, code):
    if not value:
        raise Refused(code)

class Tests(unittest.TestCase):
    def setUp(self):
        original.H = types.SimpleNamespace(require=require)
        v2.N = original

    def test_original_pin_remains_immutable(self):
        self.assertEqual(hashlib.sha256((ROOT / 'node-rollout-98.py').read_bytes()).hexdigest(), v2.ORIGINAL_SHA)
        self.assertNotEqual(v2.WORK, original.WORK)
        self.assertNotEqual(v2.STAGED, original.STAGED)

    def archive(self, malicious=False):
        stream = io.BytesIO()
        with tarfile.open(fileobj=stream, mode='w') as archive:
            members = [(original.TOP + '/bin/node', b'fictional binary', 0o755),
                       (original.TOP + '/lib/node_modules/npm/bin/npm-cli.js', b'fictional npm', 0o644)]
            for name, content, mode in members:
                member = tarfile.TarInfo('../outside' if malicious else name)
                member.mode = mode; member.size = len(content); member.uid = 12345
                archive.addfile(member, io.BytesIO(content))
            link = tarfile.TarInfo(original.TOP + '/bin/npm')
            link.type = tarfile.SYMTYPE; link.mode = 0o777
            link.linkname = '../lib/node_modules/npm/bin/npm-cli.js'
            archive.addfile(link)
        stream.seek(0)
        return tarfile.open(fileobj=stream)

    def test_explicit_extraction_never_uses_extractall_or_filters(self):
        with tempfile.TemporaryDirectory() as temporary, self.archive() as archive:
            destination = Path(temporary)
            with patch.object(tarfile.TarFile, 'extractall', side_effect=TypeError('fictional Python3.11.2 unsupported filter')):
                v2.extract_distribution(archive, destination)
            root = destination / original.TOP
            self.assertEqual((root / 'bin/node').read_bytes(), b'fictional binary')
            self.assertEqual((root / 'bin/node').stat().st_mode & 0o777, 0o755)
            self.assertEqual((root / 'lib/node_modules/npm/bin/npm-cli.js').stat().st_mode & 0o777, 0o644)
            self.assertEqual((root / 'bin/npm').resolve(), (root / 'lib/node_modules/npm/bin/npm-cli.js').resolve())
            self.assertNotEqual((root / 'bin/node').stat().st_uid, 12345)

    def test_only_proved_pre_stop_failure_is_eligible(self):
        with tempfile.TemporaryDirectory() as temporary:
            work = Path(temporary)
            (work / 'distribution').mkdir()
            archive = work / 'node.tar.xz'; archive.write_bytes(b'fictional archive'); archive.chmod(0o600)
            receipt = work / 'receipt.json'
            doc = {'status':'refused_before_writer_stop','applicationStopIssued':False,'snapshotValidated':False,
                   'error':'node_upgrade_failed','previousVersion':'v22.14.0','targetVersion':'v22.23.3','target':'jasmine','ctid':157}
            receipt.write_text(json.dumps(doc)); receipt.chmod(0o600)
            original.H.no_symlink = lambda p: None
            actual_stat = Path.stat
            def root_owned(p, *args, **kwargs):
                values = list(actual_stat(p, *args, **kwargs)); values[4] = 0
                return os.stat_result(values)
            with patch.object(v2, 'ORIGINAL_WORK', work), patch.object(Path, 'stat', new=root_owned):
                v2.eligible_original('v22.14.0')
                doc['applicationStopIssued'] = True; receipt.write_text(json.dumps(doc))
                with self.assertRaises(Refused):
                    v2.eligible_original('v22.14.0')

    def test_complete_validation_precedes_all_writes(self):
        with tempfile.TemporaryDirectory() as temporary, self.archive(malicious=True) as archive:
            destination = Path(temporary)
            with self.assertRaises(Refused):
                v2.extract_distribution(archive, destination)
            self.assertEqual(list(destination.iterdir()), [])

if __name__ == '__main__':
    unittest.main()
