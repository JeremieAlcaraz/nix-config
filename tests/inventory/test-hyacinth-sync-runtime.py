#!/usr/bin/env python3
"""Offline behavioural checks for Hermes sync; no network or real secrets."""
import os
from pathlib import Path
import subprocess
import tarfile
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "hosts/hyacinth/scripts/sync-runtime.sh"
EXCLUDES = ROOT / "hosts/hyacinth/services/hermes-gateway/hermes-runtime.exclude"


class SyncTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.runtime = self.root / "runtime"
        self.source = self.root / "source"
        self.bin = self.root / "bin"
        for directory in (self.runtime, self.source, self.bin):
            directory.mkdir()
        self.put(self.source, "pyproject.toml", '[project]\nname = "fixture"\nversion = "0.17.0"\n')
        self.put(self.source, "hermes_cli/main.py", "# source fixture\n")
        for name in (".env", ".env.production", ".venv/bin/python", "venv/bin/python", ".git/config"):
            self.put(self.source, name, "SOURCE_PRIVATE_FIXTURE")
        for name in ("config.yaml", "auth.json", ".env", "SOUL.md"):
            self.put(self.runtime, name, "RUNTIME_PRIVATE_FIXTURE")
        self.protected = [
            "state.db", "state.db-wal", "kanban.db", "verification_evidence.db",
            "response_store.db", "new-upstream.db", "new-upstream.sqlite3-shm",
            "cron/jobs.json", "cron/.tick.lock", "memories/USER.md", "sessions/s.json",
            "pairing/p.json", "platforms/p.json", "plannotator-sessions/p.json",
            "skills/local/SKILL.md", "channel_directory.json", "gateway_state.json",
            "matrix_threads.json", "skill-review-branches.json", "plannotator-confirmations.json",
        ]
        for name in self.protected:
            self.put(self.runtime, name, "CT_OWNED_FIXTURE")
        # SSH is a local transport double: archive contents, not source spelling,
        # prove what would be sent. Any unexpected command fails closed.
        ssh = self.bin / "ssh"
        ssh.write_text('''#!/bin/bash
set -euo pipefail
if [[ "$*" == *"pct status"* ]]; then exit 0; fi
if [[ "$*" == *"python3 -"* ]]; then printf '%s\\n' "${FAKE_REMOTE_VERSION:-0.17.0}"; exit 0; fi
if [[ "$*" != *"tar -xzf"* ]]; then exit 98; fi
n=0
while [[ -e "$CAPTURE/archive-$n.tgz" ]]; do n=$((n+1)); done
/bin/cat > "$CAPTURE/archive-$n.tgz"
''')
        ssh.chmod(0o755)
        self.env = dict(os.environ, PATH=f"{self.bin}:{os.environ['PATH']}",
                        HYACINTH_SOURCE_DIR=str(self.runtime),
                        HYACINTH_AGENT_SOURCE=str(self.source),
                        HYACINTH_EXCLUDE_FILE=str(EXCLUDES), CAPTURE=str(self.root))

    @staticmethod
    def put(root, name, value):
        path = root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(value)

    def run_sync(self, *args):
        result = subprocess.run(["bash", str(SCRIPT), *args], env=self.env,
                                cwd=ROOT, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertNotIn("PRIVATE_FIXTURE", result.stdout + result.stderr)
        return result

    def archive_names(self, index):
        with tarfile.open(self.root / f"archive-{index}.tgz", "r:gz") as archive:
            return {member.name.removeprefix("./") for member in archive.getmembers() if member.isfile()}

    def test_runtime_preserves_all_ct_owned_state(self):
        self.run_sync()
        runtime_names = self.archive_names(0)
        self.assertTrue({"config.yaml", "auth.json", ".env", "SOUL.md"}.issubset(runtime_names))
        self.assertTrue(set(self.protected).isdisjoint(runtime_names), runtime_names)
        source_names = self.archive_names(1)
        self.assertEqual(source_names, {"pyproject.toml", "hermes_cli/main.py"})

    def test_source_only_needs_no_local_runtime_and_sends_no_runtime(self):
        self.env["HYACINTH_SOURCE_DIR"] = str(self.root / "missing-runtime")
        self.run_sync("--source-only")
        self.assertEqual(self.archive_names(0), {"pyproject.toml", "hermes_cli/main.py"})
        self.assertFalse((self.root / "archive-1.tgz").exists())

    def test_version_upgrade_refuses_before_any_archive_is_sent(self):
        self.put(self.source, "pyproject.toml", '[project]\nversion = "0.21.5"\n')
        result = subprocess.run(["bash", str(SCRIPT), "--source-only"], env=self.env,
                                cwd=ROOT, capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("version transition refused", result.stderr)
        self.assertNotIn("staging", result.stdout)
        self.assertFalse(list(self.root.glob("archive-*.tgz")))

    def test_unreadable_live_version_fails_closed(self):
        self.env["FAKE_REMOTE_VERSION"] = "INVALID_METADATA"
        result = subprocess.run(["bash", str(SCRIPT)], env=self.env,
                                cwd=ROOT, capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn("INVALID_METADATA", result.stderr)
        self.assertFalse(list(self.root.glob("archive-*.tgz")))

    def test_initial_install_without_source_is_allowed(self):
        self.env["FAKE_REMOTE_VERSION"] = "NO_SOURCE"
        self.run_sync("--source-only")
        self.assertEqual(self.archive_names(0), {"pyproject.toml", "hermes_cli/main.py"})

    def test_active_gateway_without_source_refuses(self):
        self.env["FAKE_REMOTE_VERSION"] = "ACTIVE_WITHOUT_SOURCE"
        result = subprocess.run(["bash", str(SCRIPT), "--source-only"], env=self.env,
                                cwd=ROOT, capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(list(self.root.glob("archive-*.tgz")))

    def test_dry_run_has_no_transport_and_source_only_skips_runtime(self):
        self.env["HYACINTH_SOURCE_DIR"] = str(self.root / "missing-runtime")
        result = self.run_sync("--dry-run", "--source-only")
        self.assertIn("CT was not modified", result.stdout)
        self.assertNotIn(".env.production", result.stdout)
        self.assertFalse(list(self.root.glob("archive-*.tgz")))


if __name__ == "__main__":
    unittest.main()
