#!/usr/bin/env python3
"""Offline tests for the Hyacinth Hermes backup staging script (infra#917: plugins and hooks)."""

from __future__ import annotations

import json
import os
import sqlite3
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "hosts/hyacinth/services/hermes-gateway/backup/prepare-backup-source.py"


def write(path: Path, text: str, mode: int = 0o600) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)
    os.chmod(path, mode)


class BackupSourceTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = Path(self.tmp.name) / "home"
        for name in ("state", "kanban", "verification_evidence", "response_store"):
            self.home.mkdir(exist_ok=True)
            sqlite3.connect(self.home / f"{name}.db").execute("create table t(x)").connection.close()
        for name in ("config.yaml", "SOUL.md", ".env", "auth.json", "channel_directory.json", "gateway_state.json",
                     "matrix_threads.json", "skill-review-branches.json", "plannotator-confirmations.json"):
            write(self.home / name, "{}\n")
        write(self.home / "plugins/hello/plugin.yaml", "name: hello\n")
        write(self.home / "plugins/hello/__init__.py", "def register(ctx): pass\n")
        write(self.home / "plugins/hello/__pycache__/x.pyc", "cache")
        write(self.home / "plugins/hello/node_modules/tool.js", "tool")
        (self.home / "plugins/hello/node_modules/.bin").mkdir()
        (self.home / "plugins/hello/node_modules/.bin/tool").symlink_to("../tool.js")
        write(self.home / "plugins/.install-metadata.json", "{}\n")
        write(self.home / "hooks/ping/HOOK.yaml", "name: ping\n", 0o640)
        write(self.home / "hooks/ping/handler.py", "async def handle(e, c): pass\n")

    def tearDown(self):
        self.tmp.cleanup()

    def run_backup(self):
        out = Path(self.tmp.name) / "out" / "hermes-runtime"
        result = subprocess.run([sys.executable, str(SCRIPT), "--hermes-home", str(self.home),
                                 "--destination", str(out)], capture_output=True, text=True)
        return result, out

    def test_plugins_and_hooks_are_staged(self):
        result, out = self.run_backup()
        self.assertEqual(result.returncode, 0, result.stderr)
        manifest = json.loads((out / "manifest.json").read_text())
        paths = {e["path"]: e for e in manifest["entries"]}
        for name in ("plugins/hello/plugin.yaml", "plugins/hello/__init__.py", "plugins/.install-metadata.json",
                     "plugins/hello/node_modules/tool.js", "hooks/ping/HOOK.yaml", "hooks/ping/handler.py"):
            self.assertIn(name, paths)
            self.assertTrue((out / name).is_file())
        self.assertNotIn("plugins/hello/__pycache__/x.pyc", paths)
        self.assertEqual(paths["hooks/ping/HOOK.yaml"]["source_mode"], 0o640)
        self.assertEqual(manifest["skipped_symlinks"], 1)

    def test_symlink_outside_plugins_still_fails(self):
        (self.home / "sessions").mkdir()
        (self.home / "sessions/link").symlink_to("/etc")
        result, _ = self.run_backup()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("unsupported file type", result.stderr)

    def test_absent_plugins_and_hooks_are_optional(self):
        import shutil
        shutil.rmtree(self.home / "plugins")
        shutil.rmtree(self.home / "hooks")
        result, out = self.run_backup()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads((out / "manifest.json").read_text())["skipped_symlinks"], 0)


if __name__ == "__main__":
    unittest.main()
