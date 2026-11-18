#!/usr/bin/env python3
"""infra#903: move HERMES_HOME to the default /root/.hermes, which becomes the
hermes-config checkout (root allowlist .gitignore), on Hyacinth (CT113).

Runs on Hyacinth (piped by cutover-hermes-home.sh). Modes:
  preflight                 read-only report
  prepare  --confirm 903    stop hermes-config-sync.timer (before pushing the new layout)
  apply    --confirm 903    journaled cutover (~1 min of gateway downtime)
  rollback --confirm 903    undo the completed apply steps in reverse order
  finalize --confirm 903    remove the temporary old-path redirect

Only renames on one filesystem: nothing is copied or deleted. Archives go to
/root/archives/hermes-home-903-<ts>/. The journal forbids replaying apply.
CUTOVER_ROOT (tests only) prefixes every absolute path.
"""
from __future__ import annotations

import argparse
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import time

ROOT = Path(os.environ.get("CUTOVER_ROOT", "/"))


def p(path: str) -> Path:
    return ROOT / path.lstrip("/")


OLD = p("/root/.local/state/hermes-runtime")
NEW = p("/root/.hermes")
CHECKOUT = p("/root/c/hermes-config")
STAGE = p("/root/.cache/hermes-903-stage")
STATE = p("/root/.local/state/hermes-home-903")
JOURNAL = STATE / "journal.json"
LAUNCHER = p("/root/.local/bin/hermes")
VENV_HERMES = "/root/c/hermes-agent/venv/bin/hermes"
GATEWAY = "hermes-gateway.service"
DESKTOP = "hermes-desktop-backend.service"
SYNC_TIMER = "hermes-config-sync.timer"
SYNC_SERVICE = "hermes-config-sync.service"
BACKUP = "hermes-runtime-restic-backup.service"
LEFTOVERS = (
    "README.md", "RUNBOOK.md", "justfile", "gateway-seed", "vocabulary",
    ".stt-vocabulary-releases", "plugins/stt-vocabulary",
    "scripts/hermes-wrapper", "scripts/install-hermes-wrapper.sh",
)
STT_SKILL = "skills/productivity/stt-vocabulary-maintenance"
INSTALLS = {
    "hermes-gateway.service": "/etc/systemd/system/hermes-gateway.service",
    "hermes-desktop-backend.service": "/etc/systemd/system/hermes-desktop-backend.service",
    "ntn-update.service": "/etc/systemd/system/ntn-update.service",
    "hermes-config-sync.service": "/etc/systemd/system/hermes-config-sync.service",
    "hermes-config-sync.timer": "/etc/systemd/system/hermes-config-sync.timer",
    "hermes-runtime-restic-backup.env": "/etc/hyacinth/hermes-runtime-restic-backup.env",
    "prepare-backup-source.py": "/usr/local/libexec/hyacinth-prepare-backup",
    "hermes-config-sync.sh": "/usr/local/libexec/hermes-config-sync.sh",
    "hermes-plannotator-annotate": "/usr/local/bin/hermes-plannotator-annotate",
}


def run(*args: str, timeout: int = 60, check: bool = True) -> str:
    return subprocess.run(args, check=check, capture_output=True, text=True, timeout=timeout).stdout.strip()


def git(*args: str, repo: Path, check: bool = True) -> str:
    return run("git", "-C", str(repo), *args, check=check, timeout=120)


def unit(name: str, prop: str) -> str:
    return run("systemctl", "show", name, "-p", prop, "--value", check=False)


def active(name: str) -> bool:
    return unit(name, "ActiveState") in ("active", "activating", "reloading")


def count_skills(skills: Path) -> int:
    return sum(1 for _ in skills.resolve().rglob("SKILL.md")) if skills.exists() else 0


def gateway_state(home: Path) -> dict:
    try:
        return json.loads((home / "gateway_state.json").read_text())
    except (OSError, ValueError):
        return {}


def load_journal() -> dict | None:
    return json.loads(JOURNAL.read_text()) if JOURNAL.exists() else None


def save(journal: dict) -> None:
    STATE.mkdir(mode=0o700, parents=True, exist_ok=True)
    tmp = JOURNAL.with_suffix(".tmp")
    tmp.write_text(json.dumps(journal, indent=2) + "\n")
    os.chmod(tmp, 0o600)
    tmp.replace(JOURNAL)


def move(src: Path, dst: Path) -> None:
    dst.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    if dst.exists() or dst.is_symlink():
        raise RuntimeError(f"refusing to overwrite {dst}")
    os.rename(src, dst)


def wait_active(name: str, seconds: int = 90) -> None:
    for _ in range(seconds):
        if unit(name, "ActiveState") == "active":
            return
        time.sleep(1)
    raise RuntimeError(f"{name} did not become active")


def report() -> dict:
    checkout_git = CHECKOUT / ".git"
    data = {
        "old_home_is_real_dir": OLD.is_dir() and not OLD.is_symlink(),
        "old_skills_is_symlink": (OLD / "skills").is_symlink(),
        "new_home_exists": NEW.exists(),
        "new_home_is_git": (NEW / ".git").is_dir(),
        "checkout_exists": checkout_git.is_dir(),
        "skills_count": count_skills(OLD / "skills"),
        "leftovers_present": [rel for rel in LEFTOVERS if (OLD / rel).exists() or (OLD / rel).is_symlink()],
        "stage_complete": all((STAGE / name).is_file() for name in INSTALLS),
        "gateway_active": active(GATEWAY),
        "desktop_active": active(DESKTOP),
        "sync_timer_active": active(SYNC_TIMER),
        "backup_running": active(BACKUP),
        "active_agents": gateway_state(OLD if OLD.is_dir() else NEW).get("active_agents"),
        "journal": (load_journal() or {}).get("status"),
    }
    if data["new_home_exists"] and not data["new_home_is_git"]:
        data["new_home_mtime"] = datetime.fromtimestamp(NEW.stat().st_mtime, timezone.utc).isoformat()
    if data["checkout_exists"]:
        data["checkout_branch"] = git("branch", "--show-current", repo=CHECKOUT)
        data["checkout_clean"] = git("status", "--porcelain", repo=CHECKOUT) == ""
        data["checkout_head"] = git("rev-parse", "HEAD", repo=CHECKOUT)
        remote = git("ls-remote", "origin", "refs/heads/main", repo=CHECKOUT, check=False).split()
        data["gitea_main"] = remote[0] if remote else None
    return data


def preflight_errors(data: dict) -> list[str]:
    expected = {
        "old_home_is_real_dir": True, "old_skills_is_symlink": True, "new_home_is_git": False,
        "checkout_exists": True, "checkout_branch": "main", "checkout_clean": True,
        "stage_complete": True, "gateway_active": True, "sync_timer_active": False,
        "backup_running": False, "active_agents": 0, "journal": None,
    }
    return [f"{key}={data.get(key)!r} (expected {value!r})" for key, value in expected.items() if data.get(key) != value]


def step(journal: dict, name: str, **extra) -> None:
    journal["done"].append(name)
    journal.setdefault("data", {}).update(extra)
    save(journal)
    print(f"[cutover-903] done: {name}", flush=True)


def apply() -> dict:
    data = report()
    errors = preflight_errors(data)
    if errors:
        raise RuntimeError("preflight refused: " + "; ".join(errors))
    git("fetch", "-q", "origin", "main", repo=CHECKOUT)
    tree = set(git("ls-tree", "-r", "--name-only", "origin/main", repo=CHECKOUT).splitlines())
    if "scripts/hermes-wrapper" in tree or "SOUL.md" not in tree:
        raise RuntimeError("Gitea main does not have the #903 layout yet; push hermes-config first")
    if subprocess.run(["git", "-C", str(CHECKOUT), "merge-base", "--is-ancestor", "HEAD", "origin/main"]).returncode:
        raise RuntimeError("local hermes-config commits are not on Gitea; refusing")

    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    archive = p(f"/root/archives/hermes-home-903-{stamp}")
    archive.mkdir(mode=0o700, parents=True)
    journal = {"status": "applying", "archive": str(archive), "done": [], "data": {
        "old_head": data["checkout_head"], "skills_before": data["skills_count"],
        "desktop_was_active": data["desktop_active"],
        "launcher_before": os.readlink(LAUNCHER) if LAUNCHER.is_symlink() else None}}
    save(journal)

    run("systemctl", "start", BACKUP, timeout=1900)
    if unit(BACKUP, "Result") != "success":
        raise RuntimeError("Restic backup did not succeed; nothing else was changed")
    step(journal, "backup")

    run("systemctl", "stop", GATEWAY, DESKTOP, timeout=120)
    step(journal, "stop")

    if NEW.exists() or NEW.is_symlink():
        move(NEW, archive / "stale-dot-hermes")
    step(journal, "stale")

    moved = []
    for rel in LEFTOVERS:
        if (OLD / rel).exists() or (OLD / rel).is_symlink():
            move(OLD / rel, archive / "runtime-leftovers" / rel)
            moved.append(rel)
    step(journal, "leftovers", leftovers=moved)

    (OLD / "skills").unlink()
    move(CHECKOUT / "skills", OLD / "skills")
    move(CHECKOUT / ".git", OLD / ".git")
    move(CHECKOUT, archive / "hermes-config-checkout")
    stt = (OLD / STT_SKILL).exists()
    if stt:
        move(OLD / STT_SKILL, archive / "runtime-leftovers" / STT_SKILL)
    step(journal, "skills", stt_skill_moved=stt)

    git("reset", "-q", "origin/main", repo=OLD)
    restored = git("ls-files", "--deleted", repo=OLD).splitlines()
    if restored:
        git("checkout", "-q", "--", *restored, repo=OLD)
    # The checkout was clean at old_head: files changed upstream since then are a
    # plain fast-forward. Anything else that differs still refuses below.
    upstream = set(git("diff", "--name-only", journal["data"]["old_head"], "origin/main", repo=OLD).splitlines())
    updated = [rel for rel in git("diff", "--name-only", repo=OLD).splitlines() if rel in upstream]
    if updated:
        git("checkout", "-q", "--", *updated, repo=OLD)
    step(journal, "git", restored=restored, updated=updated)
    status = git("status", "--porcelain", repo=OLD)
    if status:
        raise RuntimeError("HERMES_HOME differs from hermes-config main after attach:\n" + status)

    move(OLD, NEW)
    OLD.symlink_to("/root/.hermes")
    step(journal, "move")

    before = archive / "installed-before"
    before.mkdir(mode=0o700)
    for name, dest in INSTALLS.items():
        target = p(dest)
        shutil.copy2(target, before / name)
        target.write_bytes((STAGE / name).read_bytes())  # keeps existing owner/mode
    LAUNCHER.parent.mkdir(parents=True, exist_ok=True)
    if LAUNCHER.is_symlink() or LAUNCHER.exists():
        LAUNCHER.unlink()
    LAUNCHER.symlink_to(VENV_HERMES)
    step(journal, "install")

    run("systemctl", "daemon-reload")
    run("systemctl", "start", GATEWAY, timeout=120)
    if journal["data"]["desktop_was_active"]:
        run("systemctl", "start", DESKTOP, timeout=120)
    wait_active(GATEWAY)
    step(journal, "start")

    run("systemctl", "start", SYNC_TIMER)
    run("systemctl", "start", SYNC_SERVICE, timeout=300)
    if unit(SYNC_SERVICE, "Result") != "success":
        raise RuntimeError("hermes-config-sync failed after cutover")
    step(journal, "sync")

    checks = verify(journal)
    journal["status"] = "applied"
    journal["data"]["verify"] = checks
    save(journal)
    return checks


def verify(journal: dict) -> dict:
    env = unit(GATEWAY, "Environment")
    checks = {
        "gateway_active": active(GATEWAY),
        "gateway_home": "HERMES_HOME=/root/.hermes" in env.split(),
        "launcher": os.readlink(LAUNCHER) == VENV_HERMES,
        "skills_count": count_skills(NEW / "skills"),
        "skills_expected": journal["data"]["skills_before"] - (1 if journal["data"].get("stt_skill_moved") else 0),
        "git_clean": git("status", "--porcelain", repo=NEW) == "",
        "secrets_ignored": all(
            subprocess.run(["git", "-C", str(NEW), "check-ignore", "-q", name]).returncode == 0
            for name in ("config.yaml", ".env", "auth.json", "state.db", "memories", "sessions")),
        "old_path_redirect": OLD.is_symlink() and os.readlink(OLD) == "/root/.hermes",
    }
    python = p("/root/c/hermes-agent/venv/bin/python")
    if python.exists():
        clean = {k: v for k, v in os.environ.items() if k != "HERMES_HOME"}
        out = subprocess.run([str(python), "-c", "from hermes_constants import get_hermes_home; print(get_hermes_home())"],
                             cwd="/root/c/hermes-agent", env=clean, capture_output=True, text=True, timeout=60)
        checks["cli_default_home"] = out.stdout.strip() == "/root/.hermes"
    failed = [k for k, v in checks.items() if v is False]
    if checks["skills_count"] < checks["skills_expected"]:
        failed.append("skills_count")
    if failed:
        raise RuntimeError(f"post-cutover checks failed: {failed} {checks}")
    return checks


def rollback() -> dict:
    journal = load_journal()
    if not journal or journal.get("status") in ("rolled-back", "finalized"):
        raise RuntimeError("nothing to roll back")
    done, data, archive = journal["done"], journal["data"], Path(journal["archive"])
    run("systemctl", "stop", SYNC_TIMER, check=False)
    if "stop" in done:
        run("systemctl", "stop", GATEWAY, DESKTOP, timeout=120, check=False)
    if "install" in done:
        for name, dest in INSTALLS.items():
            saved = archive / "installed-before" / name
            if saved.exists():
                p(dest).write_bytes(saved.read_bytes())
        if LAUNCHER.is_symlink():
            LAUNCHER.unlink()
        if data.get("launcher_before"):
            LAUNCHER.symlink_to(data["launcher_before"])
        run("systemctl", "daemon-reload")
    if "move" in done:
        if OLD.is_symlink():
            OLD.unlink()
        move(NEW, OLD)
    if "git" in done:
        git("reset", "-q", data["old_head"], repo=OLD)
        for rel in data.get("restored", []):
            (OLD / rel).unlink(missing_ok=True)
        if data.get("updated"):
            git("checkout", "-q", "--", *data["updated"], repo=OLD)
    if "skills" in done:
        if data.get("stt_skill_moved"):
            move(archive / "runtime-leftovers" / STT_SKILL, OLD / STT_SKILL)
        move(archive / "hermes-config-checkout", CHECKOUT)
        move(OLD / ".git", CHECKOUT / ".git")
        move(OLD / "skills", CHECKOUT / "skills")
        (OLD / "skills").symlink_to("/root/c/hermes-config/skills")
    if "leftovers" in done:
        for rel in data.get("leftovers", []):
            move(archive / "runtime-leftovers" / rel, OLD / rel)
    if "stale" in done and (archive / "stale-dot-hermes").exists():
        move(archive / "stale-dot-hermes", NEW)
    if not active(GATEWAY):
        run("systemctl", "start", GATEWAY, timeout=120)
        wait_active(GATEWAY)
    if data.get("desktop_was_active") and not active(DESKTOP):
        run("systemctl", "start", DESKTOP, timeout=120)
    journal["status"] = "rolled-back"
    save(journal)
    return {"rolled_back": list(reversed(done)), "sync_timer": "left stopped (Gitea main has the #903 layout)"}


def finalize() -> dict:
    journal = load_journal()
    if not journal or journal.get("status") != "applied":
        raise RuntimeError("finalize needs an applied cutover")
    if not (OLD.is_symlink() and os.readlink(OLD) == "/root/.hermes"):
        raise RuntimeError("old path is not the temporary redirect; refusing")
    OLD.unlink()
    shutil.rmtree(STAGE, ignore_errors=True)
    journal["status"] = "finalized"
    save(journal)
    return {"removed_redirect": str(OLD)}


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=("preflight", "prepare", "apply", "rollback", "finalize"))
    parser.add_argument("--confirm")
    args = parser.parse_args()
    if args.mode != "preflight" and args.confirm != "903":
        sys.exit(f"{args.mode} needs --confirm 903")
    if args.mode == "preflight":
        data = report()
        data["ready_for_apply"] = not preflight_errors(data)
        data["blockers"] = preflight_errors(data)
        result = data
    elif args.mode == "prepare":
        run("systemctl", "stop", SYNC_TIMER)
        for _ in range(300):
            if not active(SYNC_SERVICE):
                break
            time.sleep(1)
        result = {"sync_timer_active": active(SYNC_TIMER), "sync_running": active(SYNC_SERVICE)}
    else:
        try:
            result = {"apply": apply, "rollback": rollback, "finalize": finalize}[args.mode]()
        except Exception as error:  # report the step reached; rollback is a separate explicit call
            journal = load_journal() or {}
            print(json.dumps({"ok": False, "mode": args.mode, "error": str(error),
                              "done": journal.get("done")}, indent=2))
            sys.exit(1)
    print(json.dumps({"ok": True, "mode": args.mode, "result": result}, indent=2))


if __name__ == "__main__":
    main()
