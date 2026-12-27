#!/usr/bin/env python3
import copy
import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def load_module(name: str, relative_path: str):
    spec = importlib.util.spec_from_file_location(name, ROOT / relative_path)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"cannot load {relative_path}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


policy = load_module("ts_policy_sync", "scripts/tailscale/ts-policy-sync.py")
service_add = load_module("ts_service_add", "scripts/tailscale/ts-service-add.py")


class ServiceAccessPolicyTests(unittest.TestCase):
    def sync(self, acl: dict, services: list[dict]):
        return policy.sync_policy(copy.deepcopy(acl), services, [], [], [])

    def test_removed_direct_grant_drops_only_exact_match(self):
        retired = {"name": "old", "src": ["192.0.2.20"], "dst": ["192.0.2.20"], "ip": ["tcp:9900"]}
        other = {"src": ["192.0.2.20"], "dst": ["192.0.2.20"], "ip": ["tcp:22"]}
        acl = {"grants": [{k: retired[k] for k in ("src", "dst", "ip")}, other]}
        result, changes = policy.sync_policy(copy.deepcopy(acl), [], [], [], [], [retired])
        self.assertEqual(result["grants"], [other])
        self.assertEqual(len(changes), 1)
        again, changes = policy.sync_policy(copy.deepcopy(result), [], [], [], [], [retired])
        self.assertEqual(changes, [])
        with self.assertRaises(ValueError):
            policy.sync_policy(copy.deepcopy(acl), [], [retired], [], [], [retired])

    def test_tag_owners_are_added_once_and_never_rewritten(self):
        owners = {"tag:play": ["autogroup:admin"]}
        acl = {"tagOwners": {"tag:newmachine": ["autogroup:admin"]}}
        result, changes = policy.sync_policy(copy.deepcopy(acl), [], [], tag_owners=owners)
        self.assertEqual(result["tagOwners"], {**acl["tagOwners"], **owners})
        self.assertEqual(len(changes), 1)
        self.assertEqual(policy.sync_policy(copy.deepcopy(result), [], [], tag_owners=owners)[1], [])
        with self.assertRaises(ValueError):
            policy.sync_policy({"tagOwners": {"tag:play": ["autogroup:members"]}}, [], [], tag_owners=owners)

    def test_public_play_host_gets_no_ssh_source_right(self):
        config = policy.json.loads(policy.SERVICES_FILE.read_text())
        self.assertIn("tag:play", config["tagOwners"])
        for grant in config["sshGrants"] + config["directGrants"]:
            self.assertNotIn("tag:play", grant["src"])

    def test_legacy_service_keeps_historical_member_default(self):
        result, changes = self.sync({}, [{"name": "legacy", "autoApproveTag": "tag:newmachine"}])

        self.assertIn(
            {"src": ["autogroup:members"], "dst": ["svc:legacy"], "ip": ["443"]},
            result["grants"],
        )
        self.assertIn("grants add autogroup:members -> svc:legacy:443", changes)

    def test_restricted_service_uses_only_declared_sources(self):
        sources = ["192.0.2.20", "192.0.2.20", "192.0.2.20"]
        result, _ = self.sync(
            {},
            [{"name": "mimiremind", "autoApproveTag": "tag:newmachine", "accessSources": sources}],
        )

        matching = [grant for grant in result["grants"] if grant.get("dst") == ["svc:mimiremind"]]
        self.assertEqual(matching, [{"src": sources, "dst": ["svc:mimiremind"], "ip": ["443"]}])
        self.assertNotIn("autogroup:members", matching[0]["src"])

    def test_restricted_service_replaces_stale_exact_grant_and_is_idempotent(self):
        service = {
            "name": "mimiremind",
            "autoApproveTag": "tag:newmachine",
            "accessSources": ["192.0.2.20"],
        }
        acl = {
            "autoApprovers": {"services": {"svc:mimiremind": ["tag:newmachine"]}},
            "grants": [
                {"src": ["autogroup:members"], "dst": ["svc:mimiremind"], "ip": ["443"]},
                {"src": ["tag:other"], "dst": ["tag:database"], "ip": ["5432"]},
            ],
        }

        result, changes = self.sync(acl, [service])
        self.assertIn("grants remove stale exact entry for svc:mimiremind:443", changes)
        self.assertIn(
            {"src": ["192.0.2.20"], "dst": ["svc:mimiremind"], "ip": ["443"]},
            result["grants"],
        )
        self.assertIn(acl["grants"][1], result["grants"])

        second, second_changes = self.sync(result, [service])
        self.assertEqual(second, result)
        self.assertEqual(second_changes, [])

    def test_restricted_service_refuses_legacy_allow_all_acl(self):
        acl = {"acls": [{"action": "accept", "src": ["*"], "dst": ["*:*"]}]}
        service = {"name": "mimiremind", "accessSources": ["192.0.2.20"]}

        with self.assertRaisesRegex(ValueError, r"legacy ACL accepts \* -> \*:\*"):
            self.sync(acl, [service])

    def test_restricted_service_refuses_overlapping_unmanaged_grant(self):
        acl = {
            "grants": [
                {
                    "src": ["autogroup:members"],
                    "dst": ["svc:mimiremind", "svc:other"],
                    "ip": ["443"],
                }
            ]
        }
        service = {"name": "mimiremind", "accessSources": ["192.0.2.20"]}

        with self.assertRaisesRegex(ValueError, "overlapping unmanaged grant"):
            self.sync(acl, [service])

    def test_access_sources_must_be_non_empty_and_unique(self):
        for sources in ([], ["192.0.2.20", "192.0.2.20"], [42]):
            with self.subTest(sources=sources):
                with self.assertRaises(ValueError):
                    self.sync({}, [{"name": "mimiremind", "accessSources": sources}])

    def test_service_republish_preserves_access_sources(self):
        payload = {
            "services": [
                {
                    "name": "mimiremind",
                    "host": "old-host",
                    "port": 1,
                    "autoApproveTag": "tag:old",
                    "accessSources": ["192.0.2.20"],
                }
            ]
        }

        changed = service_add.upsert_service(
            payload,
            "mimiremind",
            "root@calendula",
            8787,
            "tag:newmachine",
            "http",
            "tailscale-ssh",
        )

        self.assertTrue(changed)
        self.assertEqual(payload["services"][0]["accessSources"], ["192.0.2.20"])
        self.assertEqual(payload["services"][0]["transport"], "tailscale-ssh")


if __name__ == "__main__":
    unittest.main()
