#!/usr/bin/env python3
import contextlib
import importlib.util
import io
import json
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts/tailscale/ts-allow-all-migration.py"
CONFIG = ROOT / "ops/tailscale/allow-all-migration.json"

spec = importlib.util.spec_from_file_location("ts_allow_all_migration", SCRIPT)
if spec is None or spec.loader is None:
    raise RuntimeError(f"cannot load {SCRIPT}")
migration = importlib.util.module_from_spec(spec)
spec.loader.exec_module(migration)


class AllowAllMigrationTests(unittest.TestCase):
    def setUp(self):
        self.config = {
            "version": 1,
            "migration": "replace-legacy-allow-all",
            "legacyAcl": {"action": "accept", "src": ["*"], "dst": ["*:*"]},
            "preserveDeviceDestinations": ["autogroup:member", "autogroup:tagged"],
            "preserveSubnetDestinations": ["192.0.2.10/24"],
            "restrictedServices": ["svc:mimiremind"],
            "accessTests": [
                {"src": "192.0.2.20", "accept": ["svc:mimiremind:443"]},
                {"src": "192.0.2.20", "deny": ["svc:mimiremind:443"]},
            ],
        }
        self.policy = {
            "acls": [
                {"action": "accept", "src": ["tag:github-actions"], "dst": ["*:22"]},
                {"action": "accept", "src": ["*"], "dst": ["*:*"]},
            ],
            "grants": [
                {
                    "src": ["192.0.2.20", "192.0.2.20", "192.0.2.20"],
                    "dst": ["svc:mimiremind"],
                    "ip": ["443"],
                }
            ],
            "tests": [],
        }
        self.services = [
            {"name": "svc:gitea", "ports": ["tcp:443"]},
            {"name": "svc:j12z-surrealdb", "ports": ["tcp:8000"]},
            {"name": "svc:mimiremind", "ports": ["tcp:443"]},
        ]

    def test_build_preserves_connectivity_but_excludes_restricted_service(self):
        result, metadata = migration.build_migrated_policy(self.policy, self.services, self.config)

        self.assertEqual(result["acls"], [self.policy["acls"][0]])
        self.assertIn(
            {
                "src": ["*"],
                "dst": ["autogroup:member", "autogroup:tagged", "192.0.2.10/24"],
                "ip": ["*"],
            },
            result["grants"],
        )
        self.assertIn({"src": ["*"], "dst": ["svc:gitea"], "ip": ["443"]}, result["grants"])
        self.assertIn(
            {"src": ["*"], "dst": ["svc:j12z-surrealdb"], "ip": ["8000"]}, result["grants"]
        )
        self.assertFalse(
            any(grant.get("src") == ["*"] and grant.get("dst") == ["svc:mimiremind"] for grant in result["grants"])
        )
        self.assertEqual(result["tests"], self.config["accessTests"])
        self.assertEqual(metadata["restrictedServices"], ["svc:mimiremind"])

    def test_build_preserves_explicit_service_ports_outside_advertised_endpoints(self):
        self.config["preserveServicePorts"] = {"svc:gitea": ["22"]}
        result, metadata = migration.build_migrated_policy(self.policy, self.services, self.config)
        self.assertIn({"src": ["*"], "dst": ["svc:gitea"], "ip": ["22"]}, result["grants"])
        self.assertEqual(metadata["preservedServicePorts"], {"svc:gitea": ["22"]})

    def test_build_does_not_mutate_input_policy(self):
        before = json.dumps(self.policy, sort_keys=True)
        migration.build_migrated_policy(self.policy, self.services, self.config)
        self.assertEqual(json.dumps(self.policy, sort_keys=True), before)

    def test_build_rejects_mixed_member_selector_dialects(self):
        policy = dict(
            self.policy,
            grants=self.policy["grants"]
            + [{"src": ["autogroup:members"], "dst": ["svc:gitea"], "ip": ["443"]}],
        )
        with self.assertRaisesRegex(ValueError, "must use legacy autogroup:members"):
            migration.build_migrated_policy(policy, self.services, self.config)

    def test_build_requires_exactly_one_legacy_rule(self):
        for acls in ([], [self.config["legacyAcl"], self.config["legacyAcl"]]):
            with self.subTest(acls=acls):
                policy = dict(self.policy, acls=acls)
                with self.assertRaisesRegex(ValueError, "exactly one legacy allow-all ACL"):
                    migration.build_migrated_policy(policy, self.services, self.config)

    def test_build_requires_restricted_service_and_grant(self):
        with self.assertRaisesRegex(ValueError, r"restricted service\(s\) not live"):
            migration.build_migrated_policy(self.policy, self.services[:-1], self.config)

        policy_without_grant = dict(self.policy, grants=[])
        with self.assertRaisesRegex(ValueError, "has no explicit grant"):
            migration.build_migrated_policy(policy_without_grant, self.services, self.config)

    def test_build_rejects_unsupported_ports_and_wildcard_restricted_grant(self):
        with self.assertRaisesRegex(ValueError, "has no declared ports"):
            migration.normalize_service_ports({"name": "svc:bad", "ports": []})

        wildcard_policy = dict(
            self.policy,
            grants=[{"src": ["*"], "dst": ["svc:mimiremind"], "ip": ["443"]}],
        )
        with self.assertRaisesRegex(ValueError, "wildcard source grant"):
            migration.build_migrated_policy(wildcard_policy, self.services, self.config)

    def test_plan_checksums_detect_tampering(self):
        plan = {
            "planVersion": 1,
            "migration": "replace-legacy-allow-all",
            "repositoryHead": "abc",
            "beforePolicy": self.policy,
            "afterPolicy": self.policy,
            "beforeSha256": migration.canonical_hash(self.policy),
            "afterSha256": migration.canonical_hash(self.policy),
        }
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "plan.json"
            path.write_text(json.dumps(plan))
            loaded = migration.load_plan(str(path))
            self.assertEqual(loaded["beforeSha256"], plan["beforeSha256"])

            plan["afterSha256"] = "0" * 64
            path.write_text(json.dumps(plan))
            with contextlib.redirect_stderr(io.StringIO()):
                with self.assertRaises(SystemExit):
                    migration.load_plan(str(path))

    def test_apply_and_rollback_require_exact_confirmations(self):
        with contextlib.redirect_stderr(io.StringIO()):
            with self.assertRaises(SystemExit):
                migration.command_apply("unused", "yes")
            with self.assertRaises(SystemExit):
                migration.command_rollback("unused", "yes")

    def test_apply_then_rollback_use_exact_reviewed_states(self):
        before = self.policy
        after, _ = migration.build_migrated_policy(before, self.services, self.config)
        plan = {
            "planVersion": 1,
            "migration": "replace-legacy-allow-all",
            "repositoryHead": "abc",
            "configSha256": migration.canonical_hash(self.config),
            "beforePolicy": before,
            "afterPolicy": after,
            "beforeSha256": migration.canonical_hash(before),
            "afterSha256": migration.canonical_hash(after),
            "summary": {"liveServices": migration.snapshot_live_services(self.services)},
        }

        class FakeApi:
            def __init__(self):
                self.current = before

            @staticmethod
            def decrypt_common_secrets():
                return {
                    "tailscale_oauth_client_id": "id",
                    "tailscale_oauth_client_secret": "secret",
                    "tailscale_tailnet": "example.ts.net",
                }

            @staticmethod
            def get_oauth_token(_client_id, _client_secret):
                return "token"

            def get_acl(self, _tailnet, _token):
                return "", self.current

            def put_acl(self, _tailnet, _token, policy):
                self.current = policy

        fake_api = FakeApi()
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "plan.json"
            path.write_text(json.dumps(plan))
            with (
                mock.patch.object(migration, "load_policy_api", return_value=fake_api),
                mock.patch.object(migration, "get_live_services", return_value=self.services),
                mock.patch.object(migration, "load_config", return_value=self.config),
                mock.patch.object(migration, "require_clean_repository"),
                contextlib.redirect_stdout(io.StringIO()),
            ):
                migration.command_apply(str(path), migration.APPLY_CONFIRMATION)
                self.assertEqual(fake_api.current, after)
                migration.command_rollback(str(path), migration.ROLLBACK_CONFIRMATION)
                self.assertEqual(fake_api.current, before)

    def test_repository_config_has_expected_mimiremind_matrix(self):
        config = json.loads(CONFIG.read_text())
        self.assertEqual(config["restrictedServices"], ["svc:mimiremind"])
        self.assertIn("autogroup:members", config["preserveDeviceDestinations"])
        self.assertNotIn("autogroup:member", config["preserveDeviceDestinations"])
        accept_sources = {
            test["src"]
            for test in config["accessTests"]
            if "svc:mimiremind:443" in test.get("accept", [])
        }
        deny_sources = {
            test["src"]
            for test in config["accessTests"]
            if "svc:mimiremind:443" in test.get("deny", [])
        }
        self.assertEqual(accept_sources, {"192.0.2.20", "192.0.2.20", "192.0.2.20"})
        self.assertEqual(deny_sources, {"192.0.2.20", "192.0.2.20"})
        self.assertEqual(config["preserveServicePorts"], {"svc:gitea": ["22"]})
        self.assertIn(
            {"src": "192.0.2.20", "accept": ["svc:gitea:22"]},
            config["accessTests"],
        )


if __name__ == "__main__":
    unittest.main()
