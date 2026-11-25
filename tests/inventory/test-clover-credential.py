#!/usr/bin/env python3
"""Offline tests: fake credentials/processes and private temp files only."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "ops" / "secrets"))
import clover_credential as clover

TOKEN = "ops_" + "example" * 6
KEY = b"fake-clover-key-this-is-not-real"
OTHER_KEY = b"other-fake-clover-key-do-not-use"


class Controller(unittest.TestCase):
    def test_only_fixed_reference_and_service_account(self):
        def run(cmd, **options):
            self.assertEqual(cmd, ["/safe/op", "read", "--no-newline", clover.CLOVER_REF])
            self.assertNotIn(TOKEN, cmd)
            self.assertEqual(options["env"], {"LANG": "C.UTF-8", "PATH": "/usr/bin:/bin", "OP_SERVICE_ACCOUNT_TOKEN": TOKEN})
            self.assertEqual(options["timeout"], 20)
            self.assertEqual(options["stderr"], subprocess.DEVNULL)
            return subprocess.CompletedProcess(cmd, 0, KEY)
        with patch.dict(os.environ, {"OP_CONNECT_TOKEN": "irrelevant", "OP_SESSION_test": "irrelevant", "OP_DEBUG": "true"}):
            self.assertEqual(clover.read_for_apply("/safe/op", TOKEN, runner=run), KEY)

    def test_missing_identity_or_unpinned_cli_never_runs(self):
        for tool, token in [("/safe/op", ""), ("op", TOKEN), ("/safe/other", TOKEN)]:
            with self.subTest(tool=tool), self.assertRaises(clover.CredentialError):
                clover.read_for_apply(tool, token, runner=lambda *a, **k: self.fail("unexpected subprocess"))

    def test_negative_results_do_not_leak(self):
        for code, result in [(1, KEY), (0, KEY + b"\n"), (0, b"X" * 513)]:
            with self.subTest(code=code, length=len(result)), self.assertRaises(clover.CredentialError) as err:
                clover.read_for_apply("/safe/op", TOKEN, runner=lambda *a, **k: subprocess.CompletedProcess(a, code, result))
            self.assertNotIn(KEY.decode(), str(err.exception))

    def test_cli_timeout_is_bounded_and_static(self):
        def run(*args, **kwargs):
            raise subprocess.TimeoutExpired("op", 20, output=KEY)
        with self.assertRaisesRegex(clover.CredentialError, "^clover-secret-read-unavailable$") as err:
            clover.read_for_apply("/safe/op", TOKEN, runner=run)
        self.assertTrue(err.exception.__suppress_context__)


class Target(unittest.TestCase):
    def setUp(self):
        td = tempfile.TemporaryDirectory()
        self.addCleanup(td.cleanup)
        self.root = Path(td.name)
        self.fd = os.open(self.root, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        self.addCleanup(os.close, self.fd)
        self.target = self.root / clover.KEY_NAME

    def publish(self, key=KEY):
        return clover.install_once(self.fd, key, owner=os.geteuid())

    def test_install_rebuild_and_noop_leave_private_file_only(self):
        for _ in range(2):
            self.assertTrue(self.publish())
            before = self.target.stat()
            self.assertFalse(self.publish())
            after = self.target.stat()
            self.assertEqual((before.st_ino, before.st_mtime_ns), (after.st_ino, after.st_mtime_ns))
            self.assertEqual(after.st_mode & 0o777, 0o600)
            self.assertEqual(self.target.read_bytes(), KEY)
            self.assertEqual([p.name for p in self.root.iterdir()], [clover.KEY_NAME])
            self.target.unlink()

    def test_different_value_refuses_rotation(self):
        self.publish()
        with self.assertRaisesRegex(clover.CredentialError, "no-rotation"):
            self.publish(OTHER_KEY)
        self.assertEqual(self.target.read_bytes(), KEY)

    def test_symlink_and_insecure_modes_refused(self):
        outside = self.root / "other"
        outside.write_bytes(OTHER_KEY)
        self.target.symlink_to(outside)
        with self.assertRaisesRegex(clover.CredentialError, "file-conflict"):
            self.publish()
        self.assertEqual(outside.read_bytes(), OTHER_KEY)
        self.target.unlink()
        self.publish()
        self.target.chmod(0o644)
        with self.assertRaisesRegex(clover.CredentialError, "file-conflict"):
            self.publish()
        self.root.chmod(0o755)
        with self.assertRaisesRegex(clover.CredentialError, "directory-conflict"):
            self.publish()

    def test_concurrent_target_not_overwritten_and_stage_removed(self):
        real_link = os.link
        def concurrent(*args, **kwargs):
            self.target.write_bytes(OTHER_KEY)
            return real_link(*args, **kwargs)
        with patch.object(clover.os, "link", side_effect=concurrent):
            with self.assertRaisesRegex(clover.CredentialError, "changed-during-publish"):
                self.publish()
        self.assertEqual(self.target.read_bytes(), OTHER_KEY)
        self.assertEqual([p.name for p in self.root.iterdir()], [clover.KEY_NAME])


if __name__ == "__main__":
    unittest.main(verbosity=2)
