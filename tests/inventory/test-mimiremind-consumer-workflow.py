#!/usr/bin/env python3
"""Offline failure-injection tests for the MimiRemind consumer workflow."""

from __future__ import annotations

import fcntl
import json
import os
import shutil
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path

SOURCE_ROOT = Path(__file__).resolve().parents[2]


class WorkflowTest(unittest.TestCase):
    def setUp(self) -> None:
        self.temporary = tempfile.TemporaryDirectory()
        self.base = Path(self.temporary.name)
        self.root = self.base / "repo"
        self.plan = self.base / "plans/onboarding.json"
        self.state = self.base / "state"
        self.log = self.base / "operations.log"
        for relative in (
            "scripts/mimiremind",
            "scripts/tailscale",
            "ops/mimiremind/consumers/manifests",
            "ops/mimiremind/generated",
            "ops/tailscale",
            "hosts/fixture-host",
            "hosts/calendula/scripts",
        ):
            (self.root / relative).mkdir(parents=True, exist_ok=True)
        for relative in (
            "scripts/mimiremind/consumer-workflow.py",
            "scripts/mimiremind/consumer-registry.py",
            "ops/mimiremind/consumers/v1.schema.json",
        ):
            shutil.copy(SOURCE_ROOT / relative, self.root / relative)
        os.chmod(self.root / "scripts/mimiremind/consumer-workflow.py", 0o755)
        os.chmod(self.root / "scripts/mimiremind/consumer-registry.py", 0o755)
        self.write_json(
            self.root / "hosts/fixture-host/inventory.yaml",
            {"api_version": "infra.jeremiealcaraz.com/v1", "kind": "physical", "metadata": {"name": "fixture-host", "lifecycle": "active"}},
        )
        manifest = {
            "api_version": "infra.jeremiealcaraz.com/mimiremind-consumer/v1",
            "id": "fixture-service",
            "display_name": "Fixture service",
            "host": "fixture-host",
            "kind": "application relay",
            "environment": "production",
            "sdk": "typescript",
            "scopes": ["reminders:create", "reminders:list-own", "reminders:cancel-own"],
        }
        self.write_json(self.root / "ops/mimiremind/consumers/manifests/fixture-service.yaml", manifest)
        self.write_json(
            self.root / "ops/tailscale/services.json",
            {"services": [{"name": "mimiremind", "accessSources": ["192.0.2.20"]}]},
        )
        self.write_executable(
            self.root / "scripts/tailscale/ts-policy-sync.py",
            "#!/usr/bin/env bash\nset -eu\nprintf 'tailscale-policy %s\\n' \"$*\" >>\"$MOCK_LOG\"\nif [ \"${MOCK_FAIL_TAILSCALE:-0}\" = 1 ]; then exit 43; fi\n",
        )
        self.write_executable(
            self.root / "hosts/calendula/scripts/configure-mimiremind-consumers.sh",
            "#!/usr/bin/env bash\nset -eu\nprintf 'registry %s\\n' \"$*\" >>\"$MOCK_LOG\"\nif [ \"${MOCK_FAIL_REGISTRY:-0}\" = 1 ] && [ \"$1\" = apply ]; then exit 44; fi\n",
        )
        self.crocus = self.base / "mock-crocus.py"
        self.write_executable(
            self.crocus,
            """#!/usr/bin/env python3
import json, os, sys
command = " ".join(sys.argv[1:])
with open(os.environ["MOCK_LOG"], "a") as handle: handle.write("crocus " + command + "\\n")
if "credentials issue" in command:
    print(json.dumps({"key_id":"0123456789abcdef0123","consumer_id":"fixture-service","status":"active"}))
elif "printf 'MIMIREMIND_URL=" in command:
    print("MIMIREMIND_API_TOKEN=mmr_0123456789abcdef0123_TEST_SECRET_MATERIAL")
    print("MIMIREMIND_SOURCE=fixture-service")
""",
        )
        self.tailscale = self.base / "mock-tailscale.py"
        self.write_executable(
            self.tailscale,
            """#!/usr/bin/env python3
import os, sys
command = " ".join(sys.argv[1:])
with open(os.environ["MOCK_LOG"], "a") as handle: handle.write("tailscale " + command + "\\n")
if "mktemp" in command:
    sys.stdin.buffer.read()
    if os.environ.get("MOCK_FAIL_DELIVERY") == "1":
        print("injected delivery failure", file=sys.stderr)
        raise SystemExit(42)
""",
        )
        self.run_registry("render")
        subprocess.run(["git", "-C", str(self.root), "init", "-q"], check=True)
        subprocess.run(["git", "-C", str(self.root), "config", "user.email", "fixture@example.invalid"], check=True)
        subprocess.run(["git", "-C", str(self.root), "config", "user.name", "Fixture"], check=True)
        subprocess.run(["git", "-C", str(self.root), "add", "-f", "."], check=True)
        subprocess.run(["git", "-C", str(self.root), "commit", "-qm", "fixture"], check=True)

    def tearDown(self) -> None:
        self.temporary.cleanup()

    @staticmethod
    def write_json(path: Path, value: object) -> None:
        path.write_text(json.dumps(value) + "\n")

    @staticmethod
    def write_executable(path: Path, content: str) -> None:
        path.write_text(content)
        path.chmod(0o755)

    def environment(self, **extra: str) -> dict[str, str]:
        return {
            **os.environ,
            "MIMIREMIND_CONSUMER_STATE_DIR": str(self.state),
            "MIMIREMIND_CROCUS_SSH": str(self.crocus),
            "MIMIREMIND_TAILSCALE": str(self.tailscale),
            "MOCK_LOG": str(self.log),
            **extra,
        }

    def workflow(self, *arguments: str, expected: int = 0, **environment: str) -> subprocess.CompletedProcess[str]:
        result = subprocess.run(
            [str(self.root / "scripts/mimiremind/consumer-workflow.py"), "--root", str(self.root), *arguments],
            text=True,
            capture_output=True,
            env=self.environment(**environment),
        )
        self.assertEqual(expected, result.returncode, result.stdout + result.stderr)
        return result

    def run_registry(self, command: str) -> None:
        subprocess.run(
            [str(self.root / "scripts/mimiremind/consumer-registry.py"), command, "--root", str(self.root)],
            check=True,
            capture_output=True,
        )

    def create_plan(self) -> tuple[dict, str]:
        result = self.workflow(
            "plan", "--consumer", "fixture-service", "--tailscale-source", "192.0.2.20",
            "--credential-path", "/etc/fixture/mimiremind.env", "--output", str(self.plan),
        )
        summary = json.loads(result.stdout)
        return json.loads(self.plan.read_text()), summary["plan_hash"]

    def test_new_prints_template_without_mutating_repository(self) -> None:
        before = subprocess.check_output(["git", "-C", str(self.root), "status", "--porcelain"])
        result = self.workflow(
            "new", "--consumer", "another-service", "--display-name", "Another service",
            "--host", "fixture-host", "--kind", "application relay", "--environment", "production", "--sdk", "go",
        )
        after = subprocess.check_output(["git", "-C", str(self.root), "status", "--porcelain"])
        self.assertEqual(before, after)
        self.assertIn("id: another-service", result.stdout)
        self.assertFalse(self.log.exists())

    def test_plan_is_deterministic_private_and_non_mutating(self) -> None:
        first, plan_hash = self.create_plan()
        first_bytes = self.plan.read_bytes()
        second_path = self.base / "plans/second.json"
        self.workflow(
            "plan", "--consumer", "fixture-service", "--tailscale-source", "192.0.2.20",
            "--credential-path", "/etc/fixture/mimiremind.env", "--output", str(second_path),
        )
        self.assertEqual(first_bytes, second_path.read_bytes())
        self.assertEqual(0o600, stat.S_IMODE(self.plan.stat().st_mode))
        self.assertEqual(64, len(plan_hash))
        self.assertNotRegex(first_bytes.decode().lower(), r"api_token|mmr_|password|secret")
        self.assertEqual("svc:mimiremind", first["tailscale"]["service"])
        self.assertEqual(443, first["tailscale"]["port"])
        self.assertFalse(self.log.exists())

    def test_plan_rejects_uncommitted_or_undeclared_access(self) -> None:
        manifest = self.root / "ops/mimiremind/consumers/manifests/fixture-service.yaml"
        manifest.write_text(manifest.read_text() + "\n")
        result = self.workflow(
            "plan", "--consumer", "fixture-service", "--tailscale-source", "192.0.2.20",
            "--credential-path", "/etc/fixture/mimiremind.env", "--output", str(self.plan), expected=1,
        )
        self.assertIn("differ from committed HEAD", result.stderr)
        subprocess.run(["git", "-C", str(self.root), "checkout", "--", str(manifest.relative_to(self.root))], check=True)
        result = self.workflow(
            "plan", "--consumer", "fixture-service", "--tailscale-source", "192.0.2.20",
            "--credential-path", "/etc/fixture/mimiremind.env", "--output", str(self.plan), expected=1,
        )
        self.assertIn("not committed in mimiremind accessSources", result.stderr)

    def test_altered_and_stale_plans_are_rejected_before_mutation(self) -> None:
        plan, plan_hash = self.create_plan()
        plan["credential"]["path"] = "/etc/other.env"
        self.plan.write_text(json.dumps(plan))
        result = self.workflow(
            "apply", "--plan", str(self.plan), "--phase", "tailscale", "--confirm", f"tailscale:{plan_hash}", expected=1,
        )
        self.assertIn("altered", result.stderr)
        self.assertFalse(self.log.exists())

        self.create_plan()
        (self.root / "README.md").write_text("new commit\n")
        subprocess.run(["git", "-C", str(self.root), "add", "README.md"], check=True)
        subprocess.run(["git", "-C", str(self.root), "commit", "-qm", "advance"], check=True)
        current = json.loads(self.plan.read_text())
        result = self.workflow(
            "apply", "--plan", str(self.plan), "--phase", "tailscale",
            "--confirm", f"tailscale:{current['plan_hash']}", expected=1,
        )
        self.assertIn("plan is stale", result.stderr)
        self.assertFalse(self.log.exists())

    def test_phase_confirmations_and_ordered_adapters(self) -> None:
        _, plan_hash = self.create_plan()
        result = self.workflow(
            "apply", "--plan", str(self.plan), "--phase", "tailscale", "--confirm", "wrong", expected=1,
        )
        self.assertIn(f"tailscale:{plan_hash}", result.stderr)
        self.assertFalse(self.log.exists())

        out_of_order = self.workflow(
            "apply", "--plan", str(self.plan), "--phase", "tailscale",
            "--confirm", f"tailscale:{plan_hash}", expected=1,
        )
        self.assertIn("registry", out_of_order.stderr)
        self.workflow(
            "apply", "--plan", str(self.plan), "--phase", "credential-issue", "--confirm", f"credential-issue:{plan_hash}",
        )
        self.workflow(
            "apply", "--plan", str(self.plan), "--phase", "credential-deliver", "--confirm", f"credential-deliver:{plan_hash}",
        )
        self.workflow(
            "apply", "--plan", str(self.plan), "--phase", "registry", "--confirm", f"registry:{plan_hash}",
        )
        self.workflow(
            "apply", "--plan", str(self.plan), "--phase", "tailscale", "--confirm", f"tailscale:{plan_hash}",
        )
        operations = self.log.read_text()
        self.assertIn("tailscale-policy --apply --service mimiremind", operations)
        self.assertIn("registry apply registry:", operations)

    def test_issue_delivery_check_and_revoke_never_print_secret(self) -> None:
        _, plan_hash = self.create_plan()
        issued = self.workflow(
            "apply", "--plan", str(self.plan), "--phase", "credential-issue", "--confirm", f"credential-issue:{plan_hash}",
        )
        duplicate = self.workflow(
            "apply", "--plan", str(self.plan), "--phase", "credential-issue",
            "--confirm", f"credential-issue:{plan_hash}", expected=1,
        )
        self.assertIn("already exists", duplicate.stderr)
        delivered = self.workflow(
            "apply", "--plan", str(self.plan), "--phase", "credential-deliver", "--confirm", f"credential-deliver:{plan_hash}",
        )
        self.workflow(
            "apply", "--plan", str(self.plan), "--phase", "registry", "--confirm", f"registry:{plan_hash}",
        )
        self.workflow(
            "apply", "--plan", str(self.plan), "--phase", "tailscale", "--confirm", f"tailscale:{plan_hash}",
        )
        checked = self.workflow("check", "--plan", str(self.plan), "--confirm", f"check:{plan_hash}")
        revoked = self.workflow("revoke", "--plan", str(self.plan), "--confirm", f"revoke:{plan_hash}")
        combined = issued.stdout + delivered.stdout + checked.stdout + revoked.stdout
        self.assertNotIn("TEST_SECRET_MATERIAL", combined)
        self.assertIn('"status": "delivered"', delivered.stdout)
        self.assertIn('"history": "preserved"', revoked.stdout)
        state = json.loads((self.state / "fixture-service.json").read_text())
        self.assertTrue(state["revoked"])
        operations = self.log.read_text()
        self.assertNotIn("TEST_SECRET_MATERIAL", operations)
        self.assertNotIn("TEST_SECRET_MATERIAL", self.plan.read_text())
        self.assertNotIn("TEST_SECRET_MATERIAL", (self.state / "fixture-service.json").read_text())
        self.assertIn("consumer check", operations)
        self.assertIn("credentials revoke", operations)
        self.assertIn("rm -f -- /etc/fixture/mimiremind.env", operations)

    def test_concurrent_apply_is_rejected_before_adapter_execution(self) -> None:
        _, plan_hash = self.create_plan()
        self.state.mkdir(parents=True)
        lock = self.state / "fixture-service.lock"
        with lock.open("a+b") as handle:
            fcntl.flock(handle.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
            result = self.workflow(
                "apply", "--plan", str(self.plan), "--phase", "tailscale",
                "--confirm", f"tailscale:{plan_hash}", expected=1,
            )
        self.assertIn("another workflow operation is active", result.stderr)
        self.assertFalse(self.log.exists())

    def test_tailscale_failure_rolls_back_registry_and_credential(self) -> None:
        _, plan_hash = self.create_plan()
        for phase in ("credential-issue", "credential-deliver", "registry"):
            self.workflow(
                "apply", "--plan", str(self.plan), "--phase", phase,
                "--confirm", f"{phase}:{plan_hash}",
            )
        result = self.workflow(
            "apply", "--plan", str(self.plan), "--phase", "tailscale",
            "--confirm", f"tailscale:{plan_hash}", expected=1, MOCK_FAIL_TAILSCALE="1",
        )
        self.assertIn("registry and credential were rolled back", result.stderr)
        state = json.loads((self.state / "fixture-service.json").read_text())
        self.assertTrue(state["revoked"])
        self.assertFalse(state["delivered"])
        operations = self.log.read_text()
        self.assertIn("registry rollback rollback:", operations)
        self.assertIn("credentials revoke", operations)

    def test_registry_failure_invokes_atomic_runtime_rollback(self) -> None:
        _, plan_hash = self.create_plan()
        for phase in ("credential-issue", "credential-deliver"):
            self.workflow(
                "apply", "--plan", str(self.plan), "--phase", phase,
                "--confirm", f"{phase}:{plan_hash}",
            )
        result = self.workflow(
            "apply", "--plan", str(self.plan), "--phase", "registry",
            "--confirm", f"registry:{plan_hash}", expected=1, MOCK_FAIL_REGISTRY="1",
        )
        self.assertIn("previous runtime registry was restored", result.stderr)
        operations = self.log.read_text()
        self.assertIn("registry apply registry:", operations)
        self.assertIn("registry rollback rollback:", operations)
        state = json.loads((self.state / "fixture-service.json").read_text())
        self.assertFalse(state["phases"].get("registry", False))

    def test_delivery_failure_revokes_key_and_removes_ephemeral_secret(self) -> None:
        _, plan_hash = self.create_plan()
        self.workflow(
            "apply", "--plan", str(self.plan), "--phase", "credential-issue", "--confirm", f"credential-issue:{plan_hash}",
        )
        result = self.workflow(
            "apply", "--plan", str(self.plan), "--phase", "credential-deliver",
            "--confirm", f"credential-deliver:{plan_hash}", expected=1, MOCK_FAIL_DELIVERY="1",
        )
        self.assertIn("issued key was revoked", result.stderr)
        state = json.loads((self.state / "fixture-service.json").read_text())
        self.assertTrue(state["revoked"])
        operations = self.log.read_text()
        self.assertIn("credentials revoke", operations)
        self.assertIn("rm -f -- /run/mimiremind-credentials", operations)


class CanonicalWorkflowSurfaceTest(unittest.TestCase):
    def test_just_lists_all_guarded_consumer_commands(self) -> None:
        output = subprocess.check_output(["just", "--list"], cwd=SOURCE_ROOT, text=True)
        for command in (
            "mimiremind-consumer-new",
            "mimiremind-consumer-plan",
            "mimiremind-consumer-apply",
            "mimiremind-consumer-check",
            "mimiremind-consumer-revoke",
            "mimiremind-consumer-list",
        ):
            self.assertIn(command, output)

    def test_existing_policy_keeps_intended_sources_and_denies_are_not_granted(self) -> None:
        services = json.loads((SOURCE_ROOT / "ops/tailscale/services.json").read_text())
        mimiremind = next(item for item in services["services"] if item["name"] == "mimiremind")
        self.assertEqual(
            {"192.0.2.20", "192.0.2.20", "192.0.2.20", "192.0.2.20", "192.0.2.20"},
            set(mimiremind["accessSources"]),
        )
        self.assertTrue({"192.0.2.20", "192.0.2.20"}.isdisjoint(mimiremind["accessSources"]))


if __name__ == "__main__":
    unittest.main()
