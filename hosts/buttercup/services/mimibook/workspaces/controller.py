#!/usr/bin/env python3
"""Fail-closed local controller for isolated Mimibook proposal worktrees."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import socket
import socketserver
import stat
import subprocess
import sys
import tempfile
import threading
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

API_VERSION = "infra.jeremiealcaraz.com/mimibook-workspaces/v1"
PROPOSAL_RE = re.compile(r"^prp_[0-9A-HJKMNP-TV-Z]{26}$")
BOOK_RE = re.compile(r"^[a-z0-9]+(?:-[a-z0-9]+)*$")
COMMIT_RE = re.compile(r"^(?:[0-9a-f]{40}|[0-9a-f]{64})$")
SHA256_RE = re.compile(r"^[0-9a-f]{64}$")
IDEMPOTENCY_RE = re.compile(r"^[A-Za-z0-9._:-]{1,200}$")
RUNTIME_MIRROR = Path("/srv/mimibook/repo")


class WorkspaceError(Exception):
    def __init__(self, code: str, message: str):
        super().__init__(message)
        self.code = code
        self.safe_message = message


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat().replace("+00:00", "Z")


def atomic_json(path: Path, payload: dict[str, Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    descriptor, temporary = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    try:
        with os.fdopen(descriptor, "w", encoding="utf-8") as handle:
            json.dump(payload, handle, sort_keys=True, separators=(",", ":"))
            handle.write("\n")
            handle.flush()
            os.fsync(handle.fileno())
        os.chmod(temporary, 0o640)
        os.replace(temporary, path)
    finally:
        try:
            os.unlink(temporary)
        except FileNotFoundError:
            pass


def read_json(path: Path) -> dict[str, Any]:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise WorkspaceError("state_unavailable", "Proposal workspace state is unavailable.") from error
    if not isinstance(value, dict):
        raise WorkspaceError("state_invalid", "Proposal workspace state is invalid.")
    return value


class ControllerConfig:
    def __init__(self, document: dict[str, Any], *, allow_test_remote: bool = False):
        if document.get("api_version") != API_VERSION:
            raise WorkspaceError("config_invalid", "Unsupported workspace controller configuration version.")
        self.socket_path = self._absolute(document.get("socket_path"), "socket_path")
        self.git_root = self._absolute(document.get("git_root"), "git_root")
        self.workspace_root = self._absolute(document.get("workspace_root"), "workspace_root")
        self.state_root = self._absolute(document.get("state_root"), "state_root")
        self.remote_url = document.get("remote_url")
        if self.remote_url != "https://host.tailnet.example/jeremiealcaraz/mimibook.git" and not allow_test_remote:
            raise WorkspaceError("config_invalid", "Unexpected Mimibook Git remote.")
        if not isinstance(self.remote_url, str) or not self.remote_url:
            raise WorkspaceError("config_invalid", "The Mimibook Git remote is invalid.")
        books = document.get("allowed_books")
        if not isinstance(books, list) or not books or any(not isinstance(book, str) or not BOOK_RE.fullmatch(book) for book in books):
            raise WorkspaceError("config_invalid", "The allowed book list is invalid.")
        self.allowed_books = frozenset(books)
        limits = document.get("limits")
        if not isinstance(limits, dict):
            raise WorkspaceError("config_invalid", "Workspace limits are missing.")
        self.request_bytes = self._limit(limits, "request_bytes", 1_024, 1_048_576)
        self.diff_bytes = self._limit(limits, "diff_bytes", 1_024, 4_194_304)
        self.changed_files = self._limit(limits, "changed_files", 1, 1_000)
        self.workspace_bytes = self._limit(limits, "workspace_bytes", 1_048_576, 10_737_418_240)
        self.git_timeout = self._limit(limits, "git_timeout_seconds", 1, 600)
        roots = [self.git_root, self.workspace_root, self.state_root]
        runtime = RUNTIME_MIRROR.resolve()
        resolved_roots = [root.resolve() for root in roots]
        overlap = any(
            left == right or left in right.parents or right in left.parents
            for index, left in enumerate(resolved_roots)
            for right in resolved_roots[index + 1:]
        )
        runtime_overlap = any(root == runtime or runtime in root.parents or root in runtime.parents for root in resolved_roots)
        if overlap or runtime_overlap or any(root.is_symlink() for root in roots):
            raise WorkspaceError("config_invalid", "Workspace roots must be isolated from each other and the runtime mirror.")

    @staticmethod
    def _absolute(value: Any, name: str) -> Path:
        if not isinstance(value, str) or not value.startswith("/"):
            raise WorkspaceError("config_invalid", f"{name} must be an absolute path.")
        path = Path(value)
        if path == Path("/") or ".." in path.parts:
            raise WorkspaceError("config_invalid", f"{name} is unsafe.")
        return path

    @staticmethod
    def _limit(limits: dict[str, Any], name: str, minimum: int, maximum: int) -> int:
        value = limits.get(name)
        if not isinstance(value, int) or isinstance(value, bool) or not minimum <= value <= maximum:
            raise WorkspaceError("config_invalid", f"Invalid limit: {name}.")
        return value

    @classmethod
    def load(cls, path: Path) -> "ControllerConfig":
        return cls(read_json(path))


class WorkspaceController:
    def __init__(self, config: ControllerConfig):
        self.config = config
        self.repository = config.git_root / "mimibook.git"
        self._lock = threading.RLock()
        os.umask(0o007)

    def _git(self, arguments: list[str], *, cwd: Path | None = None, check: bool = True) -> subprocess.CompletedProcess[str]:
        environment = os.environ.copy()
        environment.update({
            "GIT_TERMINAL_PROMPT": "0",
            "GIT_CONFIG_NOSYSTEM": "1",
            "HOME": str(self.config.state_root),
        })
        try:
            result = subprocess.run(
                ["git", *arguments],
                cwd=cwd or self.config.state_root,
                env=environment,
                text=True,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                timeout=self.config.git_timeout,
                check=False,
            )
        except (OSError, subprocess.TimeoutExpired) as error:
            raise WorkspaceError("git_unavailable", "The Git workspace operation could not complete.") from error
        if check and result.returncode != 0:
            detail = result.stderr.strip()
            secret = environment.get("GITEA_TOKEN", "")
            if secret:
                detail = detail.replace(secret, "[REDACTED]")
            print(json.dumps({
                "event": "git_failed",
                "command": arguments[0] if arguments else "git",
                "returncode": result.returncode,
                "detail": detail[-1200:],
            }, separators=(",", ":")), file=sys.stderr)
            raise WorkspaceError("git_failed", "The Git workspace operation failed.")
        return result

    def initialize(self, bundle: Path) -> dict[str, Any]:
        if not bundle.is_file():
            raise WorkspaceError("bundle_invalid", "A readable Git bundle is required.")
        self.config.git_root.mkdir(parents=True, exist_ok=True)
        self.config.workspace_root.mkdir(parents=True, exist_ok=True)
        self.config.state_root.mkdir(parents=True, exist_ok=True)
        if self.repository.exists():
            # The controller's primary group and umask already provide shared
            # access. Avoid Git's setgid chmod path, which is intentionally
            # blocked by the systemd RestrictSUIDSGID sandbox.
            self._git(["--git-dir", str(self.repository), "config", "core.sharedRepository", "false"])
            self.check()
            return {"initialized": True, "replayed": True}
        # `bundle verify` requires an ambient repository; bootstrap deliberately
        # runs from an isolated, non-repository state directory. Listing heads
        # validates bundle readability and clone performs the full object check.
        heads = self._git(["bundle", "list-heads", str(bundle)]).stdout.strip()
        if not heads:
            raise WorkspaceError("bundle_invalid", "The Git bundle contains no references.")
        stage = Path(tempfile.mkdtemp(prefix=".mimibook-git-", dir=self.config.git_root))
        try:
            candidate = stage / "mimibook.git"
            self._git(["clone", "--bare", "--no-hardlinks", str(bundle), str(candidate)])
            self._git(["--git-dir", str(candidate), "remote", "set-url", "origin", self.config.remote_url])
            self._git(["--git-dir", str(candidate), "config", "core.sharedRepository", "false"])
            hooks = self.config.state_root / "empty-hooks"
            hooks.mkdir(parents=True, exist_ok=True)
            self._git(["--git-dir", str(candidate), "config", "core.hooksPath", str(hooks)])
            os.replace(candidate, self.repository)
        finally:
            shutil.rmtree(stage, ignore_errors=True)
        self.check()
        return {"initialized": True, "replayed": False}

    def check(self) -> dict[str, Any]:
        if not self.repository.is_dir():
            raise WorkspaceError("repository_unavailable", "The Mimibook control repository is unavailable.")
        if self._git(["--git-dir", str(self.repository), "rev-parse", "--is-bare-repository"]).stdout.strip() != "true":
            raise WorkspaceError("repository_invalid", "The Mimibook control repository is not bare.")
        if self._git(["--git-dir", str(self.repository), "remote", "get-url", "origin"]).stdout.strip() != self.config.remote_url:
            raise WorkspaceError("repository_invalid", "The Mimibook control repository remote has drifted.")
        expected_hooks = str(self.config.state_root / "empty-hooks")
        if self._git(["--git-dir", str(self.repository), "config", "--get", "core.hooksPath"]).stdout.strip() != expected_hooks:
            raise WorkspaceError("repository_invalid", "The Mimibook control repository hook boundary has drifted.")
        self._git(["--git-dir", str(self.repository), "fsck", "--no-dangling"])
        return {"status": "ok", "api_version": API_VERSION}

    def refresh(self) -> dict[str, Any]:
        self.check()
        self._git([
            "--git-dir", str(self.repository), "fetch", "--prune", "origin",
            "+refs/heads/main:refs/remotes/origin/main",
            "+refs/heads/copilot/*:refs/remotes/origin/copilot/*",
        ])
        head = self._git(["--git-dir", str(self.repository), "rev-parse", "refs/remotes/origin/main"]).stdout.strip()
        return {"main_commit": head}

    @staticmethod
    def _proposal_id(value: Any) -> str:
        if not isinstance(value, str) or not PROPOSAL_RE.fullmatch(value):
            raise WorkspaceError("proposal_invalid", "Invalid proposal identifier.")
        return value

    def _book_id(self, value: Any) -> str:
        if not isinstance(value, str) or value not in self.config.allowed_books:
            raise WorkspaceError("book_forbidden", "The requested book is not allowed.")
        return value

    @staticmethod
    def _commit(value: Any) -> str:
        if not isinstance(value, str) or not COMMIT_RE.fullmatch(value):
            raise WorkspaceError("commit_invalid", "A full Git commit is required.")
        return value

    @staticmethod
    def branch_for(proposal_id: str) -> str:
        return f"copilot/review-{proposal_id[4:].lower()}"

    def _workspace(self, proposal_id: str) -> Path:
        candidate = self.config.workspace_root / proposal_id
        if candidate.parent != self.config.workspace_root or candidate == RUNTIME_MIRROR:
            raise WorkspaceError("workspace_forbidden", "Unsafe proposal workspace path.")
        return candidate

    def _state_path(self, proposal_id: str) -> Path:
        return self.config.state_root / f"{proposal_id}.json"

    def _metadata(self, proposal_id: str) -> dict[str, Any]:
        metadata = read_json(self._state_path(proposal_id))
        if metadata.get("proposal_id") != proposal_id:
            raise WorkspaceError("state_invalid", "Proposal workspace identity is inconsistent.")
        return metadata

    @staticmethod
    def _ensure_runtime_dependencies(workspace: Path) -> None:
        target = RUNTIME_MIRROR / "node_modules"
        if not target.is_dir():
            return
        link = workspace / "node_modules"
        if link.is_symlink() and link.resolve() == target.resolve():
            return
        if link.exists() or link.is_symlink():
            raise WorkspaceError("workspace_invalid", "Proposal dependency bridge is invalid.")
        link.symlink_to(target, target_is_directory=True)

    def prepare(self, request: dict[str, Any]) -> dict[str, Any]:
        self.check()
        proposal_id = self._proposal_id(request.get("proposal_id"))
        book_id = self._book_id(request.get("book_id"))
        base_commit = self._commit(request.get("base_commit"))
        branch = self.branch_for(proposal_id)
        if request.get("branch") not in (None, branch):
            raise WorkspaceError("branch_forbidden", "Proposal branch does not match its identifier.")
        workspace = self._workspace(proposal_id)
        state_path = self._state_path(proposal_id)
        if state_path.exists():
            metadata = self._metadata(proposal_id)
            expected = {"book_id": book_id, "base_commit": base_commit, "branch": branch}
            if any(metadata.get(key) != value for key, value in expected.items()) or not workspace.is_dir():
                raise WorkspaceError("proposal_conflict", "Existing proposal workspace does not match the request.")
            self._ensure_runtime_dependencies(workspace)
            return {"proposal_id": proposal_id, "branch": branch, "base_commit": base_commit, "replayed": True}
        if workspace.exists():
            raise WorkspaceError("proposal_conflict", "An unregistered proposal workspace already exists.")
        exists = self._git(["--git-dir", str(self.repository), "cat-file", "-e", f"{base_commit}^{{commit}}"], check=False)
        if exists.returncode != 0:
            self.refresh()
            self._git(["--git-dir", str(self.repository), "cat-file", "-e", f"{base_commit}^{{commit}}"])
        branch_exists = self._git(["--git-dir", str(self.repository), "show-ref", "--verify", f"refs/heads/{branch}"], check=False)
        if branch_exists.returncode == 0:
            raise WorkspaceError("branch_conflict", "The proposal branch already exists without matching state.")
        try:
            self._git(["--git-dir", str(self.repository), "worktree", "add", "--no-track", "-b", branch, str(workspace), base_commit])
        except WorkspaceError:
            shutil.rmtree(workspace, ignore_errors=True)
            self._git(["--git-dir", str(self.repository), "worktree", "prune"], check=False)
            self._git(["--git-dir", str(self.repository), "branch", "-D", branch], check=False)
            raise
        book_root = workspace / "books" / book_id
        if not book_root.is_dir():
            self._git(["--git-dir", str(self.repository), "worktree", "remove", "--force", str(workspace)], check=False)
            self._git(["--git-dir", str(self.repository), "branch", "-D", branch], check=False)
            raise WorkspaceError("book_unavailable", "The selected book is absent from the base commit.")
        self._ensure_runtime_dependencies(workspace)
        metadata = {
            "api_version": API_VERSION,
            "proposal_id": proposal_id,
            "book_id": book_id,
            "base_commit": base_commit,
            "branch": branch,
            "created_at": utc_now(),
            "discarded_at": None,
            "pending_publication": None,
            "publication": None,
        }
        atomic_json(state_path, metadata)
        return {"proposal_id": proposal_id, "branch": branch, "base_commit": base_commit, "replayed": False}

    @staticmethod
    def _nul_paths(value: str) -> list[str]:
        return [path for path in value.split("\0") if path]

    @staticmethod
    def _allowed_path(book_id: str, path: str) -> bool:
        chapter_prefix = f"books/{book_id}/manuscript/chapters/"
        return (path.startswith(chapter_prefix) and path.endswith(".md")) or path == f"books/{book_id}/publication/reader.typ"

    def _validate_changed_path(self, workspace: Path, book_id: str, relative: str) -> None:
        if not self._allowed_path(book_id, relative):
            raise WorkspaceError("path_forbidden", "A proposal changed a file outside its editorial allowlist.")
        candidate = workspace / relative
        current = workspace
        for part in Path(relative).parts:
            current /= part
            try:
                mode = current.lstat().st_mode
            except FileNotFoundError as error:
                raise WorkspaceError("path_forbidden", "Proposal file deletion is not allowed.") from error
            if stat.S_ISLNK(mode):
                raise WorkspaceError("path_forbidden", "Proposal symlinks are not allowed.")
        if not candidate.is_file():
            raise WorkspaceError("path_forbidden", "Proposal changes must target regular files.")

    def _workspace_size(self, workspace: Path) -> int:
        total = 0
        for root, directories, files in os.walk(workspace, followlinks=False):
            directories[:] = [name for name in directories if name != ".git"]
            for name in files:
                path = Path(root) / name
                if path.is_symlink():
                    continue
                total += path.stat().st_size
                if total > self.config.workspace_bytes:
                    raise WorkspaceError("workspace_too_large", "The proposal workspace exceeds its size limit.")
        return total

    def inspect(self, request: dict[str, Any]) -> dict[str, Any]:
        proposal_id = self._proposal_id(request.get("proposal_id"))
        metadata = self._metadata(proposal_id)
        workspace = self._workspace(proposal_id)
        if not workspace.is_dir() or not (workspace / ".git").is_file():
            raise WorkspaceError("workspace_unavailable", "The proposal workspace is unavailable.")
        self._workspace_size(workspace)
        untracked = self._nul_paths(self._git(["ls-files", "--others", "--exclude-standard", "-z"], cwd=workspace).stdout)
        if untracked:
            raise WorkspaceError("path_forbidden", "Untracked proposal files are not allowed.")
        deleted = self._nul_paths(self._git(["diff", "--name-only", "--diff-filter=D", "-z", "HEAD", "--"], cwd=workspace).stdout)
        if deleted:
            raise WorkspaceError("path_forbidden", "Proposal file deletion is not allowed.")
        changed = sorted(set(self._nul_paths(self._git(["diff", "--name-only", "-z", "HEAD", "--"], cwd=workspace).stdout)))
        if len(changed) > self.config.changed_files:
            raise WorkspaceError("too_many_files", "The proposal changes too many files.")
        for relative in changed:
            self._validate_changed_path(workspace, str(metadata["book_id"]), relative)
        digest = hashlib.sha256()
        digest.update(str(metadata["base_commit"]).encode())
        for relative in changed:
            digest.update(b"\0")
            digest.update(relative.encode())
            digest.update(b"\0")
            digest.update((workspace / relative).read_bytes())
        diff = self._git(["diff", "--no-ext-diff", "--no-color", "--unified=3", "HEAD", "--", *changed], cwd=workspace).stdout if changed else ""
        encoded_diff = diff.encode("utf-8")
        if len(encoded_diff) > self.config.diff_bytes:
            raise WorkspaceError("diff_too_large", "The proposal diff exceeds its size limit.")
        return {
            "proposal_id": proposal_id,
            "branch": metadata["branch"],
            "base_commit": metadata["base_commit"],
            "dirty": bool(changed),
            "changed_files": changed,
            "content_digest": digest.hexdigest(),
            "diff_sha256": hashlib.sha256(encoded_diff).hexdigest(),
            "diff": diff,
        }

    def publish(self, request: dict[str, Any]) -> dict[str, Any]:
        proposal_id = self._proposal_id(request.get("proposal_id"))
        expected_digest = request.get("content_digest")
        expected_diff = request.get("diff_sha256")
        if not isinstance(expected_digest, str) or not SHA256_RE.fullmatch(expected_digest):
            raise WorkspaceError("digest_invalid", "A valid content digest is required.")
        if not isinstance(expected_diff, str) or not SHA256_RE.fullmatch(expected_diff):
            raise WorkspaceError("digest_invalid", "A valid diff digest is required.")
        idempotency_key = request.get("idempotency_key")
        if not isinstance(idempotency_key, str) or not IDEMPOTENCY_RE.fullmatch(idempotency_key):
            raise WorkspaceError("idempotency_invalid", "A valid publication idempotency key is required.")
        metadata = self._metadata(proposal_id)
        published = metadata.get("publication")
        if isinstance(published, dict):
            if published.get("idempotency_key") != idempotency_key or published.get("content_digest") != expected_digest:
                raise WorkspaceError("publication_conflict", "The proposal was already published from another revision.")
            return {"proposal_id": proposal_id, "branch": metadata["branch"], "commit": published["commit"], "replayed": True}
        pending = metadata.get("pending_publication")
        if isinstance(pending, dict):
            if pending.get("idempotency_key") != idempotency_key or pending.get("content_digest") != expected_digest or pending.get("diff_sha256") != expected_diff:
                raise WorkspaceError("publication_conflict", "A different publication attempt is pending.")
            commit = str(pending["commit"])
        else:
            snapshot = self.inspect({"proposal_id": proposal_id})
            if not snapshot["dirty"]:
                raise WorkspaceError("proposal_clean", "The proposal has no changes to publish.")
            if snapshot["content_digest"] != expected_digest or snapshot["diff_sha256"] != expected_diff:
                raise WorkspaceError("proposal_stale", "The proposal changed after approval.")
            workspace = self._workspace(proposal_id)
            changed = list(snapshot["changed_files"])
            self._git(["add", "--", *changed], cwd=workspace)
            staged = sorted(set(self._nul_paths(self._git(["diff", "--cached", "--name-only", "-z", "--diff-filter=ACMRTUXB"], cwd=workspace).stdout)))
            if staged != changed:
                raise WorkspaceError("staging_conflict", "The staged proposal boundary does not match its reviewed files.")
            title = request.get("title")
            if not isinstance(title, str) or not 1 <= len(title.strip()) <= 200 or "\n" in title:
                raise WorkspaceError("title_invalid", "A bounded one-line commit title is required.")
            try:
                self._git([
                    "-c", "user.name=Mimibook Copilot",
                    "-c", "user.email=mimibook-copilot@host.tailnet.example",
                    "commit", "--no-verify", "-m", title.strip(),
                ], cwd=workspace)
            except WorkspaceError as error:
                raise WorkspaceError("commit_failed", "The approved proposal could not be committed.") from error
            commit = self._git(["rev-parse", "HEAD"], cwd=workspace).stdout.strip()
            metadata["pending_publication"] = {
                "idempotency_key": idempotency_key,
                "content_digest": expected_digest,
                "diff_sha256": expected_diff,
                "commit": commit,
            }
            atomic_json(self._state_path(proposal_id), metadata)
        branch = str(metadata["branch"])
        if branch != self.branch_for(proposal_id) or not branch.startswith("copilot/"):
            raise WorkspaceError("branch_forbidden", "The proposal publication branch is forbidden.")
        self._git(["--git-dir", str(self.repository), "push", "origin", f"{commit}:refs/heads/{branch}"])
        metadata["publication"] = {
            "idempotency_key": idempotency_key,
            "content_digest": expected_digest,
            "diff_sha256": expected_diff,
            "commit": commit,
            "published_at": utc_now(),
        }
        metadata["pending_publication"] = None
        atomic_json(self._state_path(proposal_id), metadata)
        return {"proposal_id": proposal_id, "branch": branch, "commit": commit, "replayed": False}

    def discard(self, request: dict[str, Any]) -> dict[str, Any]:
        proposal_id = self._proposal_id(request.get("proposal_id"))
        terminal_status = request.get("terminal_status")
        if terminal_status not in {"rejected", "failed", "published"}:
            raise WorkspaceError("terminal_required", "Workspace cleanup requires an explicit terminal proposal status.")
        metadata = self._metadata(proposal_id)
        workspace = self._workspace(proposal_id)
        if metadata.get("discarded_at"):
            return {"proposal_id": proposal_id, "discarded": True, "replayed": True}
        if terminal_status == "published" and not metadata.get("publication"):
            raise WorkspaceError("publication_required", "An unpublished proposal cannot be discarded as published.")
        if workspace.exists():
            self._git(["--git-dir", str(self.repository), "worktree", "remove", "--force", str(workspace)])
        if terminal_status != "published":
            self._git(["--git-dir", str(self.repository), "branch", "-D", str(metadata["branch"])], check=False)
        metadata["discarded_at"] = utc_now()
        metadata["terminal_status"] = terminal_status
        atomic_json(self._state_path(proposal_id), metadata)
        return {"proposal_id": proposal_id, "discarded": True, "replayed": False}

    def dispatch(self, request: dict[str, Any]) -> dict[str, Any]:
        operation = request.get("operation")
        with self._lock:
            if operation == "health":
                return self.check()
            if operation == "refresh":
                return self.refresh()
            if operation == "prepare":
                return self.prepare(request)
            if operation == "inspect":
                return self.inspect(request)
            if operation == "publish":
                return self.publish(request)
            if operation == "discard":
                return self.discard(request)
            raise WorkspaceError("operation_invalid", "Unsupported workspace controller operation.")


class RequestHandler(socketserver.StreamRequestHandler):
    def handle(self) -> None:
        limit = self.server.controller.config.request_bytes  # type: ignore[attr-defined]
        raw = self.rfile.readline(limit + 1)
        if len(raw) > limit or not raw.endswith(b"\n"):
            self._respond({"ok": False, "error": {"code": "request_too_large", "message": "Controller request is invalid or too large."}})
            return
        try:
            request = json.loads(raw)
            if not isinstance(request, dict):
                raise WorkspaceError("request_invalid", "Controller request must be a JSON object.")
            data = self.server.controller.dispatch(request)  # type: ignore[attr-defined]
            self._respond({"ok": True, "data": data})
        except WorkspaceError as error:
            self._respond({"ok": False, "error": {"code": error.code, "message": error.safe_message}})
        except (json.JSONDecodeError, UnicodeDecodeError):
            self._respond({"ok": False, "error": {"code": "request_invalid", "message": "Controller request is not valid JSON."}})
        except Exception:
            self._respond({"ok": False, "error": {"code": "internal_error", "message": "The workspace controller failed unexpectedly."}})

    def _respond(self, payload: dict[str, Any]) -> None:
        self.wfile.write(json.dumps(payload, separators=(",", ":")).encode("utf-8") + b"\n")


class UnixControllerServer(socketserver.ThreadingMixIn, socketserver.UnixStreamServer):
    daemon_threads = True
    allow_reuse_address = True

    def __init__(self, config: ControllerConfig, controller: WorkspaceController):
        config.socket_path.parent.mkdir(parents=True, exist_ok=True)
        try:
            config.socket_path.unlink()
        except FileNotFoundError:
            pass
        self.controller = controller
        super().__init__(str(config.socket_path), RequestHandler)
        os.chmod(config.socket_path, 0o660)


def request_socket(socket_path: Path, payload: dict[str, Any], limit: int) -> dict[str, Any]:
    encoded = json.dumps(payload, separators=(",", ":")).encode("utf-8") + b"\n"
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
        client.settimeout(10)
        client.connect(str(socket_path))
        client.sendall(encoded)
        response = b""
        while not response.endswith(b"\n") and len(response) <= limit:
            chunk = client.recv(min(65536, limit + 1 - len(response)))
            if not chunk:
                break
            response += chunk
    if len(response) > limit or not response.endswith(b"\n"):
        raise WorkspaceError("response_invalid", "Controller response is invalid or too large.")
    value = json.loads(response)
    if not isinstance(value, dict):
        raise WorkspaceError("response_invalid", "Controller response is invalid.")
    return value


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("--config", type=Path, required=True)
    subparsers = parser.add_subparsers(dest="command", required=True)
    initialize = subparsers.add_parser("init")
    initialize.add_argument("--bundle", type=Path, required=True)
    subparsers.add_parser("check")
    subparsers.add_parser("serve")
    request = subparsers.add_parser("request")
    request.add_argument("--json", required=True)
    return parser.parse_args()


def main() -> int:
    arguments = parse_args()
    try:
        config = ControllerConfig.load(arguments.config)
        controller = WorkspaceController(config)
        if arguments.command == "init":
            result = controller.initialize(arguments.bundle)
        elif arguments.command == "check":
            result = controller.check()
        elif arguments.command == "request":
            payload = json.loads(arguments.json)
            if not isinstance(payload, dict):
                raise WorkspaceError("request_invalid", "Controller request must be a JSON object.")
            result = request_socket(config.socket_path, payload, config.request_bytes + config.diff_bytes)
        else:
            with UnixControllerServer(config, controller) as server:
                server.serve_forever()
            return 0
        print(json.dumps(result, sort_keys=True))
        return 0
    except WorkspaceError as error:
        print(json.dumps({"ok": False, "error": {"code": error.code, "message": error.safe_message}}), file=sys.stderr)
        return 1
    except (json.JSONDecodeError, UnicodeDecodeError):
        print(json.dumps({"ok": False, "error": {"code": "request_invalid", "message": "Invalid JSON."}}), file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
