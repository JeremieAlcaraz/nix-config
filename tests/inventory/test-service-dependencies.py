#!/usr/bin/env python3
"""Offline dependency contract, relationship, migration and scaffold regression tests."""
from __future__ import annotations

import copy
import importlib.util
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


validator = load("dependency_validator", ROOT / "scripts/inventory/validate-host-inventory.py")
generator = load("dependency_generator", ROOT / "scripts/inventory/generate-fleet-index.py")


def review(state="partial", services=None):
    return {"coverage": state, "services": services or [], "evidence": ["README.md"],
            "notes": "Périmètre testé ; providers externes à compléter."}


def relation(target="provider/api"):
    return {"target": target, "purpose": "API documentaire", "evidence": ["README.md"]}


class Relationships(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="service-dependencies-")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.check = validator.Validator(self.root, ROOT / "schemas/host-inventory/v1.schema.json", True)
        self.inventories = []
        for name in ("consumer", "provider"):
            directory = self.root / "hosts" / name
            directory.mkdir(parents=True)
            (directory / "README.md").write_text("Non-secret fixture documentation.\n")
            self.inventories.append(validator.Inventory(directory / "inventory.yaml", {
                "metadata": {"name": name, "lifecycle": "active"},
                "spec": {"workloads": [{"name": "api", "dependencies": review()}]},
            }, True))

    def workload(self, index=0):
        return self.inventories[index].data["spec"]["workloads"][0]

    def findings(self):
        self.check._validate_service_dependencies(self.inventories)
        return {finding.code for finding in self.check.findings}

    def test_cross_host_and_same_host(self):
        self.workload()["dependencies"]["services"] = [relation(), relation("consumer/local")]
        self.inventories[0].data["spec"]["workloads"].append({"name": "local"})
        self.assertEqual(self.findings(), set())

    def test_missing_host(self):
        self.workload()["dependencies"]["services"] = [relation("missing/api")]
        self.assertIn("DEPENDENCY_TARGET_NOT_FOUND", self.findings())

    def test_missing_workload(self):
        self.workload()["dependencies"]["services"] = [relation("provider/missing")]
        self.assertIn("DEPENDENCY_TARGET_NOT_FOUND", self.findings())

    def test_incoming_reference_after_rename(self):
        self.workload()["dependencies"]["services"] = [relation()]
        self.workload(1)["name"] = "renamed"
        self.assertIn("DEPENDENCY_TARGET_NOT_FOUND", self.findings())

    def test_incoming_reference_after_removal(self):
        self.workload()["dependencies"]["services"] = [relation()]
        self.inventories.pop()
        self.assertIn("DEPENDENCY_TARGET_NOT_FOUND", self.findings())

    def test_duplicate_workload(self):
        self.inventories[1].data["spec"]["workloads"].append({"name": "api"})
        self.assertIn("DUPLICATE_WORKLOAD", self.findings())

    def test_duplicate_target_even_with_different_usage(self):
        other = relation()
        other["purpose"] = "Autre usage"
        self.workload()["dependencies"]["services"] = [relation(), other]
        self.assertIn("DUPLICATE_DEPENDENCY", self.findings())

    def test_self_reference(self):
        self.workload()["dependencies"]["services"] = [relation("consumer/api")]
        self.assertIn("DEPENDENCY_SELF_REFERENCE", self.findings())

    def test_application_cycle_is_valid(self):
        self.workload()["dependencies"]["services"] = [relation()]
        self.workload(1)["dependencies"]["services"] = [relation("consumer/api")]
        self.assertEqual(self.findings(), set())

    def test_retired_declared_workload_remains_resolvable(self):
        self.workload()["dependencies"]["services"] = [relation()]
        self.inventories[1].data["metadata"]["lifecycle"] = "retired"
        self.assertEqual(self.findings(), set())

    def test_missing_field_remains_compatible(self):
        del self.workload()["dependencies"]
        self.assertEqual(self.findings(), set())

    def test_missing_review_evidence(self):
        self.workload()["dependencies"]["evidence"] = ["missing.md"]
        self.assertIn("DEPENDENCY_EVIDENCE_NOT_FOUND", self.findings())

    def test_missing_relation_evidence(self):
        item = relation()
        item["evidence"] = ["missing.md"]
        self.workload()["dependencies"]["services"] = [item]
        self.assertIn("DEPENDENCY_EVIDENCE_NOT_FOUND", self.findings())

    def test_repo_reference(self):
        self.workload()["dependencies"]["evidence"] = ["repo://hosts/provider/README.md"]
        self.assertEqual(self.findings(), set())

    def test_escaping_symlink(self):
        with tempfile.TemporaryDirectory() as external:
            target = Path(external) / "outside.md"
            target.write_text("outside\n")
            (self.root / "hosts/consumer/link.md").symlink_to(target)
            self.workload()["dependencies"]["evidence"] = ["link.md"]
            self.assertIn("DEPENDENCY_EVIDENCE_NOT_FOUND", self.findings())

    def test_secret_manifest_evidence_refused_without_reading(self):
        path = self.root / "hosts/consumer/secrets/private.json"
        path.parent.mkdir()
        path.write_text("not parsed by dependency validator")
        self.workload()["dependencies"]["evidence"] = ["secrets/private.json"]
        self.assertIn("DEPENDENCY_EVIDENCE_UNSAFE", self.findings())

    def test_runtime_env_evidence_refused(self):
        (self.root / "hosts/consumer/daemon.env").write_text("not read")
        self.workload()["dependencies"]["evidence"] = ["daemon.env"]
        self.assertIn("DEPENDENCY_EVIDENCE_UNSAFE", self.findings())


class Schema(unittest.TestCase):
    def test_coverage_and_identity_matrix(self):
        schema = json.loads((ROOT / "schemas/host-inventory/v1.schema.json").read_text())
        workload_schema = {"$schema": schema["$schema"], "$defs": schema["$defs"],
                           "$ref": "#/$defs/workload"}
        base = {"name": "api", "source": "services/api", "runtime": "none", "code_source": "unknown"}
        cases = [("legacy", base, True)]
        for state in ("unreviewed", "partial", "reviewed"):
            cases.append((state, {**base, "dependencies": review(state)}, True))
        cases.append(("reviewed-with-relations", {**base, "dependencies": review("reviewed", [relation()])}, True))
        for name, key, value in [
            ("unknown-state", "coverage", "complete"),
            ("empty-notes", "notes", " "),
            ("no-proof", "evidence", []),
            ("extra-field", "unexpected", True),
        ]:
            dependency = review()
            dependency[key] = value
            cases.append((name, {**base, "dependencies": dependency}, False))
        cases.append(("unreviewed-not-a-claim", {**base, "dependencies": review("unreviewed", [relation()])}, False))
        for target in ("provider", "provider/api/extra", "provider/api?token=x", "../api", "https://provider/api"):
            cases.append(("invalid-target-" + target, {**base, "dependencies": review(services=[relation(target)])}, False))
        dependency = review(services=[relation()])
        dependency["services"][0]["evidence"] = []
        cases.append(("relation-no-proof", {**base, "dependencies": dependency}, False))
        dependency = review(services=[relation()])
        dependency["services"][0]["purpose"] = " "
        cases.append(("relation-no-purpose", {**base, "dependencies": dependency}, False))
        dependency = review()
        dependency["evidence"] = ["../../outside.md"]
        cases.append(("path-traversal", {**base, "dependencies": dependency}, False))
        with tempfile.TemporaryDirectory() as temp:
            schema_path = Path(temp) / "schema.json"
            data_path = Path(temp) / "data.json"
            schema_path.write_text(json.dumps(workload_schema))
            for name, data, valid in cases:
                with self.subTest(name=name):
                    data_path.write_text(json.dumps(data))
                    command = validator.Validator(ROOT, schema_path, True)._schema_command()
                    result = subprocess.run([*command, "--schemafile", str(schema_path), str(data_path)],
                                            capture_output=True, text=True)
                    self.assertEqual(result.returncode == 0, valid, result.stdout + result.stderr)


class Migration(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.fleet = generator.build_fleet(ROOT)

    def test_every_declared_workload_has_explicit_coverage(self):
        for inventory in sorted((ROOT / "hosts").glob("*/inventory.yaml")):
            data = generator.load_yaml(inventory)
            for workload in data.get("spec", {}).get("workloads", []):
                self.assertIn("dependencies", workload, str(inventory))
                self.assertIn(workload["dependencies"]["coverage"], ("partial", "reviewed", "unreviewed"))

    def test_five_historical_links_have_verified_replacements(self):
        actual = {(f"{host['name']}/{w['name']}", item["target"])
                  for host in self.fleet["hosts"] for w in host["workloads"]
                  for item in w["dependencies"]["services"]}
        expected = {
            ("bellflower/matrix-gmessages", "larkspur/matrix-core"),
            ("carnation/matrix-instagram", "larkspur/matrix-core"),
            ("fuchsia/matrix-meta", "larkspur/matrix-core"),
            ("anemone/pi-telegram-channel", "clover/cliproxyapi"),
            ("anemone/pi-telegram-channel", "anemone/mimifit"),
        }
        self.assertTrue(expected <= actual)

    def test_projection_preserves_review_and_evidence(self):
        for host in self.fleet["hosts"]:
            source = generator.load_yaml(ROOT / "hosts" / host["name"] / "inventory.yaml")
            original = {w["name"]: w.get("dependencies") for w in source["spec"].get("workloads", [])}
            for workload in host["workloads"]:
                if original[workload["name"]] is not None:
                    self.assertEqual(original[workload["name"]], workload["dependencies"])

    def test_report_covers_every_host_and_is_deterministic(self):
        report = generator.render_dependency_review(self.fleet)
        self.assertEqual(report, generator.render_dependency_review(copy.deepcopy(self.fleet)))
        for host in self.fleet["hosts"]:
            self.assertIn(f"| {host['name']}/", report)
        self.assertIn("aucune conclusion", report)

    def test_generated_coverage_drift_is_detected(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "hosts").mkdir()
            command = [sys.executable, str(ROOT / "scripts/inventory/generate-fleet-index.py"), "--root", str(root)]
            first = subprocess.run(command, capture_output=True, text=True)
            self.assertEqual(first.returncode, 0, first.stderr)
            report = root / "hosts/dependencies.md"
            report.write_text("stale coverage report\\n")
            check = subprocess.run([*command, "--check"], capture_output=True, text=True)
            self.assertNotEqual(check.returncode, 0)
            self.assertIn("hosts/dependencies.md", check.stderr)
            self.assertEqual(report.read_text(), "stale coverage report\\n")

    def test_cli_checks_incoming_references_after_rename(self):
        fixtures = load("dependency_validator_fixtures", ROOT / "tests/inventory/test-validator.py")
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            fixtures.prepare_valid_fleet(root)
            consumer_path = root / "hosts/anemone/inventory.yaml"
            consumer = generator.load_yaml(consumer_path)
            item = relation("magnolia/nix-cache")
            item["evidence"] = ["runbook.md"]
            consumer["spec"]["workloads"][0]["dependencies"] = review(services=[item])
            consumer["spec"]["workloads"][0]["dependencies"]["evidence"] = ["runbook.md"]
            consumer_path.write_text(json.dumps(consumer))
            result = fixtures.run_validator(root, strict=True)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            provider_path = root / "hosts/magnolia/inventory.yaml"
            provider = generator.load_yaml(provider_path)
            provider["spec"]["workloads"][0]["name"] = "renamed-cache"
            provider_path.write_text(json.dumps(provider))
            result = fixtures.run_validator(root, strict=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("DEPENDENCY_TARGET_NOT_FOUND", result.stdout)
            self.assertIn("anemone/mimifit -> magnolia/nix-cache", result.stdout)

    def test_missing_field_projects_unknown_not_reviewed_empty(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            path = root / "hosts/fixture/inventory.yaml"
            path.parent.mkdir(parents=True)
            path.write_text(json.dumps({"kind": "physical", "metadata": {
                "name": "fixture", "lifecycle": "active", "environment": "lab", "description": "fixture"},
                "spec": {"workloads": [{"name": "app", "source": "services/app", "runtime": "none", "code_source": "unknown"}]}}))
            workload = generator.build_fleet(root)["hosts"][0]["workloads"][0]
            self.assertEqual(workload["dependencies"]["coverage"], "unreviewed")
            self.assertEqual(workload["dependencies"]["evidence"], [])

    def test_scaffold_never_claims_no_dependencies(self):
        template = generator.load_yaml(ROOT / "ops/proxmox/lxc-app-host/templates/host/inventory.yaml")
        dependency = template["spec"]["workloads"][0]["dependencies"]
        self.assertEqual(dependency["coverage"], "unreviewed")
        self.assertEqual(dependency["services"], [])
        self.assertTrue(dependency["notes"])


if __name__ == "__main__":
    unittest.main(verbosity=2)
