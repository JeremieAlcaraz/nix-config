#!/usr/bin/env python3
"""Offline tests for the declarative MimiRemind consumer registry."""

from __future__ import annotations

import json
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts/mimiremind/consumer-registry.py"
SCHEMA = ROOT / "ops/mimiremind/consumers/v1.schema.json"

BASE = {
    "api_version": "infra.jeremiealcaraz.com/mimiremind-consumer/v1",
    "id": "fixture-service",
    "display_name": "Fixture service",
    "host": "fixture-host",
    "kind": "application relay",
    "environment": "production",
    "sdk": "typescript",
    "scopes": ["reminders:create", "reminders:list-own", "reminders:cancel-own"],
}


class RegistryTest(unittest.TestCase):
    def setUp(self) -> None:
        self.temporary = tempfile.TemporaryDirectory()
        self.root = Path(self.temporary.name)
        (self.root / "hosts/fixture-host").mkdir(parents=True)
        (self.root / "hosts/other-host").mkdir(parents=True)
        (self.root / "ops/mimiremind/consumers/manifests").mkdir(parents=True)
        (self.root / "ops/mimiremind/generated").mkdir(parents=True)
        shutil.copy(SCHEMA, self.root / "ops/mimiremind/consumers/v1.schema.json")
        for host in ("fixture-host", "other-host"):
            self.write_json(
                self.root / f"hosts/{host}/inventory.yaml",
                {
                    "api_version": "infra.jeremiealcaraz.com/v1",
                    "kind": "physical",
                    "metadata": {"name": host, "lifecycle": "active"},
                },
            )

    def tearDown(self) -> None:
        self.temporary.cleanup()

    @staticmethod
    def write_json(path: Path, value: object) -> None:
        path.write_text(json.dumps(value) + "\n")

    def write_manifest(self, value: dict, name: str = "consumer.yaml") -> Path:
        path = self.root / "ops/mimiremind/consumers/manifests" / name
        self.write_json(path, value)
        return path

    def run_registry(self, command: str, *, expected: int = 0) -> subprocess.CompletedProcess[str]:
        result = subprocess.run(
            [str(SCRIPT), command, "--root", str(self.root)],
            text=True,
            capture_output=True,
        )
        self.assertEqual(expected, result.returncode, result.stdout + result.stderr)
        return result

    def test_render_is_deterministic_and_runtime_output_is_minimal(self) -> None:
        second = dict(BASE, id="another-service", display_name="Another", host="other-host", sdk="go")
        self.write_manifest(BASE, "z.yaml")
        self.write_manifest(second, "a.yaml")
        self.run_registry("render")
        output = self.root / "ops/mimiremind/generated/consumers.json"
        first = output.read_bytes()
        self.run_registry("render")
        self.assertEqual(first, output.read_bytes())
        registry = json.loads(first)
        self.assertEqual(["another-service", "fixture-service"], [item["id"] for item in registry["consumers"]])
        self.assertNotIn("sdk", first.decode())
        self.assertNotIn("scopes", first.decode())
        self.assertNotRegex(first.decode().lower(), r"token|password|secret|credential")
        self.run_registry("check")

    def test_check_rejects_stale_generated_registry(self) -> None:
        self.write_manifest(BASE)
        self.run_registry("render")
        changed = dict(BASE, display_name="Changed")
        self.write_manifest(changed)
        result = self.run_registry("check", expected=1)
        self.assertIn("generated registry is stale", result.stderr)

    def test_host_move_preserves_consumer_identity(self) -> None:
        self.write_manifest(BASE)
        self.run_registry("render")
        before = json.loads((self.root / "ops/mimiremind/generated/consumers.json").read_text())
        self.write_manifest(dict(BASE, host="other-host"))
        self.run_registry("render")
        after = json.loads((self.root / "ops/mimiremind/generated/consumers.json").read_text())
        self.assertEqual(before["consumers"][0]["id"], after["consumers"][0]["id"])
        self.assertNotEqual(before["consumers"][0]["host"], after["consumers"][0]["host"])

    def assert_invalid(self, update: dict, message: str) -> None:
        manifest = dict(BASE)
        manifest.update(update)
        self.write_manifest(manifest)
        result = self.run_registry("validate", expected=1)
        self.assertIn(message, result.stderr)

    def test_rejects_unknown_host(self) -> None:
        self.assert_invalid({"host": "missing-host"}, "not a known active v1 host")

    def test_rejects_host_as_identity(self) -> None:
        self.assert_invalid({"id": "fixture-host"}, "not host name")

    def test_rejects_unknown_scope(self) -> None:
        self.assert_invalid({"scopes": ["reminders:create", "reminders:admin"]}, "unknown scopes")

    def test_rejects_duplicate_scope(self) -> None:
        self.assert_invalid({"scopes": ["reminders:create", "reminders:create"]}, "duplicate scopes")

    def test_rejects_unknown_and_secret_like_fields(self) -> None:
        self.assert_invalid({"api_token": "must-not-exist"}, "unknown fields")

    def test_rejects_duplicate_consumer_id(self) -> None:
        self.write_manifest(BASE, "first.yaml")
        self.write_manifest(dict(BASE, host="other-host"), "second.yaml")
        result = self.run_registry("validate", expected=1)
        self.assertIn("duplicate consumer id", result.stderr)

    def test_rejects_unsupported_contract_values(self) -> None:
        cases = (
            ({"api_version": "infra.jeremiealcaraz.com/mimiremind-consumer/v2"}, "unsupported api_version"),
            ({"id": "Invalid_ID"}, "invalid consumer id"),
            ({"kind": "host"}, "invalid kind"),
            ({"environment": "unknown"}, "invalid environment"),
            ({"sdk": "cli"}, "invalid sdk"),
            ({"scopes": []}, "non-empty string array"),
        )
        for update, message in cases:
            with self.subTest(update=update):
                for path in (self.root / "ops/mimiremind/consumers/manifests").glob("*.yaml"):
                    path.unlink()
                self.assert_invalid(update, message)


class CanonicalRegistryTest(unittest.TestCase):
    def test_canonical_registry_is_current_and_preserves_existing_metadata(self) -> None:
        result = subprocess.run([str(SCRIPT), "check", "--root", str(ROOT)], text=True, capture_output=True)
        self.assertEqual(0, result.returncode, result.stdout + result.stderr)
        registry = json.loads((ROOT / "ops/mimiremind/generated/consumers.json").read_text())
        self.assertEqual(
            [
                ("mimihome", "Mimihome", "application relay", "personal", "heather"),
                ("mimirelation", "MimiRelation", "application relay", "production", "jasmine"),
                ("pi-local", "Pi local", "Pi extension", "personal", "marigold"),
                ("pi-worker", "Pi worker", "remote Pi runtime", "production", "aster"),
            ],
            [(item["id"], item["display_name"], item["kind"], item["environment"], item["host"]) for item in registry["consumers"]],
        )


if __name__ == "__main__":
    unittest.main()
