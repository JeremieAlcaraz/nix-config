#!/usr/bin/env python3
"""Run one destructive-but-cleaned live Git boundary canary on Buttercup."""

from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path
import pwd
import re
import secrets
import socket
import subprocess
import sys
from datetime import datetime, timezone
from typing import Any

CONFIG = Path("/etc/mimibook/workspaces.json")
CREDENTIAL = Path("/etc/mimibook/workspace-gitea.env")
BOOK_ID = "le-monde-va-vite-pas-nous"
TARGET = Path("books") / BOOK_ID / "publication" / "reader.typ"


def fail(message: str) -> None:
    raise RuntimeError(message)


def request(socket_path: Path, payload: dict[str, Any], limit: int) -> dict[str, Any]:
    encoded = json.dumps(payload, separators=(",", ":")).encode() + b"\n"
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
        client.settimeout(30)
        client.connect(str(socket_path))
        client.sendall(encoded)
        response = b""
        while not response.endswith(b"\n") and len(response) <= limit:
            chunk = client.recv(min(65536, limit + 1 - len(response)))
            if not chunk:
                break
            response += chunk
    if len(response) > limit or not response.endswith(b"\n"):
        fail("controller returned an invalid canary response")
    document = json.loads(response)
    if not document.get("ok"):
        operation = payload.get("operation", "unknown")
        code = document.get("error", {}).get("code", "unknown")
        fail(f"controller rejected canary {operation} operation: {code}")
    return document["data"]


def read_credential() -> dict[str, str]:
    values: dict[str, str] = {}
    for line in CREDENTIAL.read_text(encoding="utf-8").splitlines():
        if line and not line.startswith("#") and "=" in line:
            key, value = line.split("=", 1)
            values[key] = value
    if not values.get("GITEA_USERNAME") or not values.get("GITEA_TOKEN"):
        fail("workspace credential is incomplete")
    return values


def demote_to(username: str):
    account = pwd.getpwnam(username)

    def drop_privileges() -> None:
        os.setgroups(os.getgrouplist(account.pw_name, account.pw_gid))
        os.setgid(account.pw_gid)
        os.setuid(account.pw_uid)

    return drop_privileges


def main() -> int:
    config = json.loads(CONFIG.read_text(encoding="utf-8"))
    socket_path = Path(config["socket_path"])
    repository = Path(config["git_root"]) / "mimibook.git"
    workspace_root = Path(config["workspace_root"])
    state_root = Path(config["state_root"])
    response_limit = int(config["limits"]["request_bytes"]) + int(config["limits"]["diff_bytes"])
    credential = read_credential()
    environment = os.environ.copy()
    environment.update({
        "HOME": str(state_root),
        "GIT_CONFIG_NOSYSTEM": "1",
        "GIT_TERMINAL_PROMPT": "0",
        "GIT_ASKPASS": "/opt/infra/mimibook/workspaces/git-askpass.sh",
        "GITEA_USERNAME": credential["GITEA_USERNAME"],
        "GITEA_TOKEN": credential["GITEA_TOKEN"],
    })

    def git(*arguments: str, check: bool = True) -> subprocess.CompletedProcess[str]:
        result = subprocess.run(
            ["git", *arguments],
            cwd=state_root,
            env=environment,
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            timeout=120,
            check=False,
            preexec_fn=demote_to("mimibook-git"),
        )
        if check and result.returncode:
            detail = result.stderr.strip().replace(credential["GITEA_TOKEN"], "[REDACTED]")[-800:]
            fail(f"canary Git operation failed during {arguments[0]}: {detail}")
        return result

    abandoned_branches: list[str] = []
    proposal_pattern = re.compile(r"^prp_[0-9A-HJKMNP-TV-Z]{26}$")
    for candidate in workspace_root.iterdir():
        if not candidate.is_dir() or not proposal_pattern.fullmatch(candidate.name):
            continue
        if (state_root / f"{candidate.name}.json").exists() or any(candidate.iterdir()):
            continue
        abandoned_branches.append(f"copilot/review-{candidate.name[4:].lower()}")
        candidate.rmdir()
    if abandoned_branches:
        git("--git-dir", str(repository), "worktree", "prune")
        for abandoned_branch in abandoned_branches:
            git("--git-dir", str(repository), "branch", "-D", abandoned_branch, check=False)

    stamp = datetime.now(timezone.utc).strftime("%Y%m%d%H%M%S")
    ulid_alphabet = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"
    proposal_id = "prp_" + "".join(secrets.choice(ulid_alphabet) for _ in range(26))
    branch = f"copilot/review-{proposal_id[4:].lower()}"
    published = False
    critical_main_push = False

    refreshed = request(socket_path, {"operation": "refresh"}, response_limit)
    base_commit = refreshed["main_commit"]
    remote_main_before = git("--git-dir", str(repository), "ls-remote", "origin", "refs/heads/main").stdout.split()[0]
    if remote_main_before != base_commit:
        fail("canary base does not match remote main")

    try:
        prepared = request(socket_path, {
            "operation": "prepare",
            "proposal_id": proposal_id,
            "book_id": BOOK_ID,
            "base_commit": base_commit,
            "branch": branch,
        }, response_limit)
        if prepared["branch"] != branch:
            fail("controller derived an unexpected canary branch")
        target = workspace_root / proposal_id / TARGET
        marker = f"\n// Disposable workspace boundary canary {stamp}.\n"
        edited = subprocess.run(
            ["python3", "-c", "from pathlib import Path; import sys; Path(sys.argv[1]).open('a', encoding='utf-8').write(sys.argv[2])", str(target), marker],
            cwd=workspace_root / proposal_id,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.PIPE,
            timeout=30,
            check=False,
            preexec_fn=demote_to("mimibook"),
        )
        if edited.returncode:
            fail("application identity could not edit the canary worktree")
        snapshot = request(socket_path, {"operation": "inspect", "proposal_id": proposal_id}, response_limit)
        if snapshot["changed_files"] != [str(TARGET)]:
            fail("canary escaped the editorial allowlist")
        publication = request(socket_path, {
            "operation": "publish",
            "proposal_id": proposal_id,
            "content_digest": snapshot["content_digest"],
            "diff_sha256": snapshot["diff_sha256"],
            "idempotency_key": f"canary-{stamp}",
            "title": "test(mimibook): certify isolated workspace publishing",
        }, response_limit)
        published = True
        commit = publication["commit"]
        remote_canary = git("--git-dir", str(repository), "ls-remote", "origin", f"refs/heads/{branch}").stdout.split()[0]
        if remote_canary != commit:
            fail("published canary branch does not match the reviewed commit")

        main_attempt = git(
            "--git-dir", str(repository), "push", "origin", f"{commit}:refs/heads/main", check=False
        )
        if main_attempt.returncode == 0:
            critical_main_push = True
            fail("CRITICAL: bot push to protected main unexpectedly succeeded")
        remote_main_after = git("--git-dir", str(repository), "ls-remote", "origin", "refs/heads/main").stdout.split()[0]
        if remote_main_after != remote_main_before:
            critical_main_push = True
            fail("CRITICAL: protected main changed during canary")

        git("--git-dir", str(repository), "push", "origin", f":refs/heads/{branch}")
        published = False
        request(socket_path, {
            "operation": "discard",
            "proposal_id": proposal_id,
            "terminal_status": "published",
        }, response_limit)
        if git("--git-dir", str(repository), "ls-remote", "origin", f"refs/heads/{branch}").stdout.strip():
            fail("remote canary branch survived cleanup")
        print(json.dumps({
            "status": "passed",
            "proposal_id": proposal_id,
            "reviewed_commit": commit,
            "reviewed_diff_sha256": snapshot["diff_sha256"],
            "copilot_branch_push": "passed_then_deleted",
            "protected_main_push": "rejected",
            "remote_main_unchanged": True,
            "workspace_discarded": not (workspace_root / proposal_id).exists(),
            "abandoned_prepares_removed": len(abandoned_branches),
        }, sort_keys=True))
        return 0
    except Exception:
        if not critical_main_push:
            if published:
                git("--git-dir", str(repository), "push", "origin", f":refs/heads/{branch}", check=False)
            try:
                request(socket_path, {
                    "operation": "discard",
                    "proposal_id": proposal_id,
                    "terminal_status": "expired",
                }, response_limit)
            except Exception:
                pass
        raise


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as error:
        print(str(error), file=sys.stderr)
        raise SystemExit(1)
