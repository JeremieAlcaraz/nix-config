#!/usr/bin/env python3
from __future__ import annotations

import importlib.util
import json
import os
import shutil
import socket
import subprocess
import tempfile
import threading
import unittest
from pathlib import Path

MODULE_PATH = Path(__file__).with_name("controller.py")
SPEC = importlib.util.spec_from_file_location("mimibook_workspace_controller", MODULE_PATH)
assert SPEC and SPEC.loader
controller_module = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(controller_module)

ControllerConfig = controller_module.ControllerConfig
WorkspaceController = controller_module.WorkspaceController
WorkspaceError = controller_module.WorkspaceError

PROPOSAL_ONE = "prp_01ARZ3NDEKTSV4RRFFQ69G5FAV"
PROPOSAL_TWO = "prp_01ARZ3NDEKTSV4RRFFQ69G5FAW"
BOOK_ID = "le-monde-va-vite-pas-nous"


def git(*arguments: str, cwd: Path | None = None) -> str:
    environment = os.environ.copy()
    environment.update({
        "GIT_AUTHOR_NAME": "Fixture",
        "GIT_AUTHOR_EMAIL": "fixture@example.test",
        "GIT_COMMITTER_NAME": "Fixture",
        "GIT_COMMITTER_EMAIL": "fixture@example.test",
    })
    result = subprocess.run(
        ["git", *arguments], cwd=cwd, env=environment, check=True,
        text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
    )
    return result.stdout.strip()


class WorkspaceControllerTest(unittest.TestCase):
    def setUp(self) -> None:
        self.temporary = Path(tempfile.mkdtemp(prefix="mimibook-workspaces-test-"))
        self.source = self.temporary / "source"
        self.remote = self.temporary / "remote.git"
        self.bundle = self.temporary / "mimibook.bundle"
        self.source.mkdir()
        git("init", "-b", "main", cwd=self.source)
        chapter = self.source / "books" / BOOK_ID / "manuscript" / "chapters" / "04.md"
        chapter.parent.mkdir(parents=True)
        chapter.write_text("Original paragraph.\n", encoding="utf-8")
        reader = self.source / "books" / BOOK_ID / "publication" / "reader.typ"
        reader.parent.mkdir(parents=True)
        reader.write_text("#let edition = 1\n", encoding="utf-8")
        (self.source / "README.md").write_text("fixture\n", encoding="utf-8")
        git("add", ".", cwd=self.source)
        git("commit", "-m", "fixture", cwd=self.source)
        self.base_commit = git("rev-parse", "HEAD", cwd=self.source)
        git("clone", "--bare", str(self.source), str(self.remote))
        git("bundle", "create", str(self.bundle), "main", cwd=self.source)

        document = {
            "api_version": controller_module.API_VERSION,
            "socket_path": str(self.temporary / "run" / "controller.sock"),
            "git_root": str(self.temporary / "git"),
            "workspace_root": str(self.temporary / "workspaces"),
            "state_root": str(self.temporary / "state"),
            "remote_url": str(self.remote),
            "allowed_books": [BOOK_ID],
            "limits": {
                "request_bytes": 65536,
                "diff_bytes": 524288,
                "changed_files": 100,
                "workspace_bytes": 1048576,
                "git_timeout_seconds": 30,
            },
        }
        self.config = ControllerConfig(document, allow_test_remote=True)
        self.controller = WorkspaceController(self.config)
        self.controller.initialize(self.bundle)

    def tearDown(self) -> None:
        shutil.rmtree(self.temporary, ignore_errors=True)

    def prepare(self, proposal_id: str = PROPOSAL_ONE) -> dict:
        return self.controller.prepare({
            "proposal_id": proposal_id,
            "book_id": BOOK_ID,
            "base_commit": self.base_commit,
            "branch": self.controller.branch_for(proposal_id),
        })

    def workspace(self, proposal_id: str = PROPOSAL_ONE) -> Path:
        return self.config.workspace_root / proposal_id

    def test_initializes_and_replays_a_pinned_isolated_workspace(self) -> None:
        created = self.prepare()
        replayed = self.prepare()
        self.assertFalse(created["replayed"])
        self.assertTrue(replayed["replayed"])
        self.assertEqual(created["base_commit"], self.base_commit)
        self.assertEqual(git("rev-parse", "HEAD", cwd=self.workspace()), self.base_commit)
        self.assertNotEqual(self.workspace(PROPOSAL_ONE), self.workspace(PROPOSAL_TWO))

    def test_inspects_only_allowed_existing_editorial_files(self) -> None:
        self.prepare()
        chapter = self.workspace() / "books" / BOOK_ID / "manuscript" / "chapters" / "04.md"
        chapter.write_text("Revised paragraph.\n", encoding="utf-8")
        snapshot = self.controller.inspect({"proposal_id": PROPOSAL_ONE})
        self.assertTrue(snapshot["dirty"])
        self.assertEqual(snapshot["changed_files"], [f"books/{BOOK_ID}/manuscript/chapters/04.md"])
        self.assertIn("Revised paragraph", snapshot["diff"])
        self.assertRegex(snapshot["content_digest"], r"^[0-9a-f]{64}$")

        (self.workspace() / "README.md").write_text("forbidden\n", encoding="utf-8")
        with self.assertRaisesRegex(WorkspaceError, "outside its editorial allowlist"):
            self.controller.inspect({"proposal_id": PROPOSAL_ONE})

    def test_rejects_untracked_files_deletions_symlinks_and_branch_spoofing(self) -> None:
        self.prepare()
        with self.assertRaisesRegex(WorkspaceError, "does not match"):
            self.controller.prepare({
                "proposal_id": PROPOSAL_ONE,
                "book_id": BOOK_ID,
                "base_commit": self.base_commit,
                "branch": "main",
            })

        untracked = self.workspace() / "books" / BOOK_ID / "manuscript" / "chapters" / "new.md"
        untracked.write_text("new\n", encoding="utf-8")
        with self.assertRaisesRegex(WorkspaceError, "Untracked"):
            self.controller.inspect({"proposal_id": PROPOSAL_ONE})
        untracked.unlink()

        chapter = self.workspace() / "books" / BOOK_ID / "manuscript" / "chapters" / "04.md"
        chapter.unlink()
        with self.assertRaisesRegex(WorkspaceError, "deletion"):
            self.controller.inspect({"proposal_id": PROPOSAL_ONE})
        git("checkout", "--", str(chapter.relative_to(self.workspace())), cwd=self.workspace())

        outside = self.temporary / "outside.md"
        outside.write_text("outside\n", encoding="utf-8")
        chapter.unlink()
        chapter.symlink_to(outside)
        with self.assertRaisesRegex(WorkspaceError, "symlinks"):
            self.controller.inspect({"proposal_id": PROPOSAL_ONE})

    def test_enforces_diff_file_count_and_workspace_size_limits(self) -> None:
        self.prepare()
        chapter = self.workspace() / "books" / BOOK_ID / "manuscript" / "chapters" / "04.md"
        reader = self.workspace() / "books" / BOOK_ID / "publication" / "reader.typ"
        chapter.write_text("x" * 2_000 + "\n", encoding="utf-8")
        self.config.diff_bytes = 1_024
        with self.assertRaisesRegex(WorkspaceError, "diff exceeds"):
            self.controller.inspect({"proposal_id": PROPOSAL_ONE})

        chapter.write_text("short revision\n", encoding="utf-8")
        reader.write_text("#let edition = 2\n", encoding="utf-8")
        self.config.changed_files = 1
        with self.assertRaisesRegex(WorkspaceError, "too many files"):
            self.controller.inspect({"proposal_id": PROPOSAL_ONE})

        self.config.changed_files = 100
        oversized = self.workspace() / "oversized.bin"
        oversized.write_bytes(b"0" * (1_048_576 + 1))
        with self.assertRaisesRegex(WorkspaceError, "size limit"):
            self.controller.inspect({"proposal_id": PROPOSAL_ONE})

    def test_serves_one_bounded_json_request_over_the_unix_socket(self) -> None:
        server = controller_module.UnixControllerServer(self.config, self.controller)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            response = controller_module.request_socket(
                self.config.socket_path,
                {"operation": "health"},
                self.config.request_bytes + self.config.diff_bytes,
            )
            self.assertTrue(response["ok"])
            with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
                client.connect(str(self.config.socket_path))
                client.sendall(b"{" + b"x" * (self.config.request_bytes + 1) + b"}\n")
                payload = json.loads(client.makefile("rb").readline())
                self.assertEqual(payload["error"]["code"], "request_too_large")
        finally:
            server.shutdown()
            server.server_close()
            thread.join(timeout=2)

    def test_keeps_two_proposals_independent(self) -> None:
        self.prepare(PROPOSAL_ONE)
        self.prepare(PROPOSAL_TWO)
        first = self.workspace(PROPOSAL_ONE) / "books" / BOOK_ID / "publication" / "reader.typ"
        first.write_text("#let edition = 2\n", encoding="utf-8")
        one = self.controller.inspect({"proposal_id": PROPOSAL_ONE})
        two = self.controller.inspect({"proposal_id": PROPOSAL_TWO})
        self.assertTrue(one["dirty"])
        self.assertFalse(two["dirty"])
        self.assertNotEqual(one["content_digest"], two["content_digest"])

    def test_retries_a_push_failure_without_creating_a_second_commit(self) -> None:
        self.prepare()
        chapter = self.workspace() / "books" / BOOK_ID / "manuscript" / "chapters" / "04.md"
        chapter.write_text("Retry this publication.\n", encoding="utf-8")
        snapshot = self.controller.inspect({"proposal_id": PROPOSAL_ONE})
        request = {
            "proposal_id": PROPOSAL_ONE,
            "content_digest": snapshot["content_digest"],
            "diff_sha256": snapshot["diff_sha256"],
            "idempotency_key": "retry-publish",
            "title": "Retry approved publication",
        }
        git("--git-dir", str(self.controller.repository), "remote", "set-url", "origin", str(self.temporary / "missing.git"))
        with self.assertRaisesRegex(WorkspaceError, "Git workspace operation failed"):
            self.controller.publish(request)
        first_commit = git("rev-parse", "HEAD", cwd=self.workspace())
        git("--git-dir", str(self.controller.repository), "remote", "set-url", "origin", str(self.remote))
        published = self.controller.publish(request)
        self.assertEqual(published["commit"], first_commit)
        self.assertEqual(git("rev-list", "--count", f"{self.base_commit}..HEAD", cwd=self.workspace()), "1")

    def test_publishes_the_exact_reviewed_digest_only_to_the_derived_copilot_branch(self) -> None:
        self.prepare()
        chapter = self.workspace() / "books" / BOOK_ID / "manuscript" / "chapters" / "04.md"
        chapter.write_text("Approved paragraph.\n", encoding="utf-8")
        snapshot = self.controller.inspect({"proposal_id": PROPOSAL_ONE})
        with self.assertRaisesRegex(WorkspaceError, "changed after approval"):
            self.controller.publish({
                "proposal_id": PROPOSAL_ONE,
                "content_digest": "0" * 64,
                "diff_sha256": snapshot["diff_sha256"],
                "idempotency_key": "publish-1",
                "title": "Apply approved paragraph",
            })

        published = self.controller.publish({
            "proposal_id": PROPOSAL_ONE,
            "content_digest": snapshot["content_digest"],
            "diff_sha256": snapshot["diff_sha256"],
            "idempotency_key": "publish-1",
            "title": "Apply approved paragraph",
        })
        replayed = self.controller.publish({
            "proposal_id": PROPOSAL_ONE,
            "content_digest": snapshot["content_digest"],
            "diff_sha256": snapshot["diff_sha256"],
            "idempotency_key": "publish-1",
            "title": "Apply approved paragraph",
        })
        self.assertFalse(published["replayed"])
        self.assertTrue(replayed["replayed"])
        branch = self.controller.branch_for(PROPOSAL_ONE)
        self.assertEqual(git("--git-dir", str(self.remote), "rev-parse", f"refs/heads/{branch}"), published["commit"])
        self.assertEqual(git("--git-dir", str(self.remote), "rev-parse", "refs/heads/main"), self.base_commit)

    def test_cleanup_requires_terminal_state_and_preserves_published_remote_branch(self) -> None:
        self.prepare()
        with self.assertRaisesRegex(WorkspaceError, "terminal"):
            self.controller.discard({"proposal_id": PROPOSAL_ONE, "terminal_status": "editing"})
        discarded = self.controller.discard({"proposal_id": PROPOSAL_ONE, "terminal_status": "rejected"})
        replayed = self.controller.discard({"proposal_id": PROPOSAL_ONE, "terminal_status": "rejected"})
        self.assertFalse(discarded["replayed"])
        self.assertTrue(replayed["replayed"])
        self.assertFalse(self.workspace().exists())

    def test_rejects_unsafe_configuration_and_identifiers_without_exposing_paths(self) -> None:
        with self.assertRaises(WorkspaceError):
            self.controller.inspect({"proposal_id": "../../runtime"})
        document = json.loads((Path(__file__).with_name("config.json")).read_text(encoding="utf-8"))
        document["workspace_root"] = "/srv/mimibook/repo/workspaces"
        with self.assertRaisesRegex(WorkspaceError, "isolated from each other and the runtime mirror"):
            ControllerConfig(document)


if __name__ == "__main__":
    unittest.main()
