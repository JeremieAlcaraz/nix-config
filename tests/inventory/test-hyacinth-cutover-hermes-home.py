#!/usr/bin/env python3
"""Offline rehearsal of hosts/hyacinth/scripts/cutover-hermes-home.py (infra#903).

A fake root, a fake systemctl and a local bare repository standing in for Gitea.
"""
from __future__ import annotations

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

REPO = Path(__file__).resolve().parents[2]
SCRIPT = REPO / "hosts/hyacinth/scripts/cutover-hermes-home.py"

SYSTEMCTL = r'''#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
state_file = Path(os.environ["FAKE_SYSTEMD"])
state = json.loads(state_file.read_text())
args = sys.argv[1:]
verb = args[0]
if verb == "show":
    name, prop = args[1], args[3]
    unit = state.setdefault(name, {"ActiveState": "inactive", "Result": "success"})
    if prop == "Environment":
        path = Path(os.environ["CUTOVER_ROOT"]) / "etc/systemd/system" / name
        print(" ".join(l.split("=", 1)[1] for l in path.read_text().splitlines() if l.startswith("Environment=")) if path.exists() else "")
    else:
        print(unit.get(prop, ""))
elif verb in ("start", "stop"):
    for name in args[1:]:
        unit = state.setdefault(name, {"Result": "success"})
        if verb == "start" and name == os.environ.get("FAKE_FAIL_START"):
            unit["Result"] = "exit-code"
            state_file.write_text(json.dumps(state)); sys.exit(1)
        if name.endswith(".timer") or name.endswith("-desktop-backend.service") or name == "hermes-gateway.service":
            unit["ActiveState"] = "active" if verb == "start" else "inactive"
        else:
            unit["ActiveState"] = "inactive"
            unit["Result"] = "success"
state_file.write_text(json.dumps(state))
'''

OLD_GITIGNORE = "/skills/*\n!/skills/mine/\n/plugins/\n"
NEW_GITIGNORE = "/*\n!/.gitignore\n!/README.md\n!/SOUL.md\n!/skills/\n/skills/*\n!/skills/.versioned-skills\n!/skills/mine/\n"


def sh(*args, cwd=None):
    return subprocess.run(args, cwd=cwd, check=True, capture_output=True, text=True).stdout.strip()


def write(path: Path, text: str = "x\n") -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)
    return path


class CutoverTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        base = Path(self.tmp.name)
        self.root = base / "root-fs"
        r = self.root
        self.old = r / "root/.local/state/hermes-runtime"
        self.new = r / "root/.hermes"
        self.checkout = r / "root/c/hermes-config"
        bindir = base / "bin"
        write(bindir / "systemctl", SYSTEMCTL).chmod(0o755)
        self.systemd = base / "systemd.json"
        self.systemd.write_text(json.dumps({
            "hermes-gateway.service": {"ActiveState": "active", "Result": "success"},
            "hermes-desktop-backend.service": {"ActiveState": "active", "Result": "success"},
            "hermes-config-sync.timer": {"ActiveState": "inactive", "Result": "success"},
        }))
        git_env = {"GIT_AUTHOR_NAME": "t", "GIT_AUTHOR_EMAIL": "t@t", "GIT_COMMITTER_NAME": "t",
                   "GIT_COMMITTER_EMAIL": "t@t", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1"}
        self.env = {**os.environ, **git_env, "PATH": f"{bindir}:{os.environ['PATH']}",
                    "FAKE_SYSTEMD": str(self.systemd), "CUTOVER_ROOT": str(r)}
        os.environ.update(git_env)

        # Gitea stand-in with the old layout, cloned as the Hyacinth checkout.
        origin = base / "origin.git"
        sh("git", "init", "-q", "--bare", "-b", "main", str(origin))
        seed = base / "seed"
        sh("git", "clone", "-q", str(origin), str(seed))
        write(seed / ".gitignore", OLD_GITIGNORE)
        write(seed / "README.md", "old readme\n")
        write(seed / "SOUL.md", "soul\n")
        write(seed / "scripts/hermes-wrapper", "#!/bin/sh\n")
        write(seed / "skills/mine/SKILL.md")
        write(seed / "skills/.versioned-skills", "mine\nproductivity/stt-vocabulary-maintenance\n")
        write(seed / "skills/productivity/stt-vocabulary-maintenance/SKILL.md")
        sh("git", "add", "-Af", ".", cwd=seed)
        sh("git", "commit", "-qm", "old", cwd=seed)
        sh("git", "push", "-q", "origin", "main", cwd=seed)
        sh("git", "clone", "-q", str(origin), str(self.checkout))
        write(self.checkout / "skills/bundled/SKILL.md")  # installed by Hermes, ignored
        self.old_head = sh("git", "-C", str(self.checkout), "rev-parse", "HEAD")
        # New layout pushed to Gitea (the timer is stopped, so the checkout lags).
        sh("git", "rm", "-rq", "scripts", "skills/productivity", cwd=seed)
        write(seed / ".gitignore", NEW_GITIGNORE)
        write(seed / "README.md", "new readme\n")
        write(seed / "skills/.versioned-skills", "mine\n")
        sh("git", "add", "-Af", ".", cwd=seed)
        sh("git", "commit", "-qm", "new", cwd=seed)
        sh("git", "push", "-q", "origin", "main", cwd=seed)

        # Live runtime with leftovers, a skills symlink and a stale ~/.hermes.
        for name in ("config.yaml", ".env", "auth.json", "state.db", "SOUL.md"):
            write(self.old / name, "soul\n" if name == "SOUL.md" else "secret\n")
        write(self.old / "gateway_state.json", json.dumps({"active_agents": 0}))
        write(self.old / "memories/m")
        write(self.old / "sessions/s")
        write(self.old / "scripts/reminder.sh")
        write(self.old / "scripts/hermes-wrapper")
        write(self.old / "README.md", "copied readme\n")
        write(self.old / "vocabulary/dictionary.yaml")
        (self.old / "plugins").mkdir()
        (self.old / "plugins/stt-vocabulary").symlink_to("/nowhere")
        (self.old / "skills").symlink_to(self.checkout / "skills")
        write(self.new / "auth.json", "stale\n")
        launcher = r / "root/.local/bin/hermes"
        launcher.parent.mkdir(parents=True)
        launcher.symlink_to("/root/c/hermes-config/scripts/hermes-wrapper")
        self.installed = {}
        for dest in ("etc/systemd/system/hermes-gateway.service", "etc/systemd/system/hermes-desktop-backend.service",
                     "etc/systemd/system/ntn-update.service", "etc/systemd/system/hermes-config-sync.service",
                     "etc/systemd/system/hermes-config-sync.timer", "etc/hyacinth/hermes-runtime-restic-backup.env",
                     "usr/local/libexec/hyacinth-prepare-backup", "usr/local/libexec/hermes-config-sync.sh",
                     "usr/local/bin/hermes-plannotator-annotate"):
            self.installed[dest] = write(r / dest, "Environment=HERMES_HOME=/root/.local/state/hermes-runtime\n")
        stage = r / "root/.cache/hermes-903-stage"
        for name in ("hermes-gateway.service", "hermes-desktop-backend.service", "ntn-update.service",
                     "hermes-config-sync.service", "hermes-config-sync.timer", "hermes-runtime-restic-backup.env",
                     "prepare-backup-source.py", "hermes-config-sync.sh", "hermes-plannotator-annotate"):
            write(stage / name, "Environment=HERMES_HOME=/root/.hermes\n")

    def tearDown(self):
        self.tmp.cleanup()

    def cutover(self, *args, **env):
        result = subprocess.run([sys.executable, str(SCRIPT), *args], env={**self.env, **env},
                                capture_output=True, text=True)
        return result.returncode, json.loads(result.stdout[result.stdout.index("{\n"):])

    def test_apply_then_rollback(self):
        code, out = self.cutover("preflight")
        self.assertEqual(code, 0)
        self.assertTrue(out["result"]["ready_for_apply"], out["result"]["blockers"])
        self.assertEqual(out["result"]["skills_count"], 3)

        code, out = self.cutover("apply", "--confirm", "903")
        self.assertEqual(code, 0, out)
        self.assertTrue(self.new.is_dir() and (self.new / ".git").is_dir())
        self.assertFalse((self.new / "skills").is_symlink())
        self.assertEqual(os.readlink(self.old), "/root/.hermes")
        self.assertEqual(sh("git", "-C", str(self.new), "status", "--porcelain"), "")
        self.assertEqual(sh("git", "-C", str(self.new), "ls-files"),
                         ".gitignore\nREADME.md\nSOUL.md\nskills/.versioned-skills\nskills/mine/SKILL.md")
        self.assertTrue((self.new / "skills/bundled/SKILL.md").exists())
        self.assertFalse((self.new / "skills/productivity/stt-vocabulary-maintenance").exists())
        self.assertEqual((self.new / "config.yaml").read_text(), "secret\n")
        self.assertTrue((self.new / "scripts/reminder.sh").exists())
        self.assertFalse((self.new / "scripts/hermes-wrapper").exists())
        self.assertFalse(self.checkout.exists())
        self.assertEqual(os.readlink(self.root / "root/.local/bin/hermes"), "/root/c/hermes-agent/venv/bin/hermes")
        self.assertIn("/root/.hermes", self.installed["etc/systemd/system/hermes-gateway.service"].read_text())
        self.assertEqual(out["result"]["skills_count"], 2)
        self.assertEqual((self.new / "skills/.versioned-skills").read_text(), "mine\n")

        code, out = self.cutover("apply", "--confirm", "903")
        self.assertEqual(code, 1, "apply must never replay")

        code, out = self.cutover("rollback", "--confirm", "903")
        self.assertEqual(code, 0, out)
        self.assertTrue(self.old.is_dir() and not self.old.is_symlink())
        self.assertEqual(os.readlink(self.old / "skills"), "/root/c/hermes-config/skills")
        self.assertEqual(sh("git", "-C", str(self.checkout), "rev-parse", "HEAD"), self.old_head)
        self.assertEqual(sh("git", "-C", str(self.checkout), "status", "--porcelain"), "")
        self.assertTrue((self.checkout / "skills/productivity/stt-vocabulary-maintenance/SKILL.md").exists())
        self.assertEqual((self.checkout / "skills/.versioned-skills").read_text(), "mine\nproductivity/stt-vocabulary-maintenance\n")
        self.assertEqual((self.old / "README.md").read_text(), "copied readme\n")
        self.assertTrue((self.old / "plugins/stt-vocabulary").is_symlink())
        self.assertEqual((self.new / "auth.json").read_text(), "stale\n")
        self.assertIn("hermes-runtime", self.installed["etc/systemd/system/hermes-gateway.service"].read_text())
        self.assertEqual(os.readlink(self.root / "root/.local/bin/hermes"), "/root/c/hermes-config/scripts/hermes-wrapper")
        state = json.loads(self.systemd.read_text())
        self.assertEqual(state["hermes-gateway.service"]["ActiveState"], "active")
        self.assertEqual(state["hermes-config-sync.timer"]["ActiveState"], "inactive")

    def test_failed_backup_changes_nothing(self):
        code, out = self.cutover("apply", "--confirm", "903", FAKE_FAIL_START="hermes-runtime-restic-backup.service")
        self.assertEqual(code, 1)
        self.assertEqual(out["done"], [])
        self.assertTrue((self.old / "skills").is_symlink())
        self.assertTrue((self.checkout / ".git").is_dir())
        self.assertEqual(json.loads(self.systemd.read_text())["hermes-gateway.service"]["ActiveState"], "active")

    def test_refuses_while_sync_timer_runs_or_agents_busy(self):
        state = json.loads(self.systemd.read_text())
        state["hermes-config-sync.timer"]["ActiveState"] = "active"
        self.systemd.write_text(json.dumps(state))
        write(self.old / "gateway_state.json", json.dumps({"active_agents": 1}))
        code, out = self.cutover("apply", "--confirm", "903")
        self.assertEqual(code, 1)
        self.assertIn("sync_timer_active", out["error"])
        self.assertIn("active_agents", out["error"])

    def test_refuses_local_edit_not_from_gitea(self):
        write(self.checkout / "skills/mine/SKILL.md", "edited\n")
        sh("git", "-C", str(self.checkout), "commit", "-qam", "local")
        sh("git", "-C", str(self.checkout), "push", "-q", "origin", "HEAD:refs/heads/side")
        write(self.checkout / "skills/mine/SKILL.md", "edited again\n")
        code, out = self.cutover("apply", "--confirm", "903")
        self.assertEqual(code, 1)
        self.assertIn("checkout_clean", out["error"])

    def test_needs_confirmation(self):
        result = subprocess.run([sys.executable, str(SCRIPT), "apply"], env=self.env, capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)


if __name__ == "__main__":
    unittest.main()
