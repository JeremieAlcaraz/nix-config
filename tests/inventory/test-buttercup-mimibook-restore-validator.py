#!/usr/bin/env python3
import json
from pathlib import Path
import sqlite3
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
VALIDATOR = ROOT / "hosts/buttercup/services/mimibook/backup/validate-restored-backup.py"
PROPOSAL_ID = "prp_01ARZ3NDEKTSV4RRFFQ69G5FAV"


class ButtercupMimibookRestoreValidatorTest(unittest.TestCase):
    def fixture(self, root: Path) -> Path:
        database = root / "le-monde-va-vite-pas-nous.sqlite"
        connection = sqlite3.connect(database)
        connection.execute("CREATE TABLE example(id INTEGER PRIMARY KEY)")
        connection.commit()
        connection.close()
        git_root = root / "workspace-system/git/mimibook.git"
        git_root.mkdir(parents=True)
        (git_root / "HEAD").write_text("ref: refs/heads/main\n", encoding="utf-8")
        (git_root / "config").write_text("[core]\n\tbare = true\n", encoding="utf-8")
        (root / "workspace-system/workspaces").mkdir(parents=True)
        state = root / "workspace-system/controller-state"
        state.mkdir(parents=True)
        (state / f"{PROPOSAL_ID}.json").write_text(json.dumps({
            "proposal_id": PROPOSAL_ID,
            "branch": f"copilot/review-{PROPOSAL_ID[4:].lower()}",
        }), encoding="utf-8")
        (root / "manifest.json").write_text(json.dumps({
            "format": 2,
            "service": "mimibook.service",
            "databases": [database.name],
            "workspace_system": True,
        }), encoding="utf-8")
        return state / f"{PROPOSAL_ID}.json"

    def test_accepts_format_two_with_workspace_evidence(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.fixture(root)
            result = subprocess.run(["python3", str(VALIDATOR), str(root)], text=True, capture_output=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertTrue(json.loads(result.stdout)["workspace_system"])

    def test_rejects_mismatched_workspace_identity(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            metadata = self.fixture(root)
            payload = json.loads(metadata.read_text())
            payload["branch"] = "main"
            metadata.write_text(json.dumps(payload), encoding="utf-8")
            result = subprocess.run(["python3", str(VALIDATOR), str(root)], text=True, capture_output=True)
            self.assertNotEqual(result.returncode, 0)


if __name__ == "__main__":
    unittest.main()
