#!/usr/bin/env python3
import copy
import importlib.util
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location("plan", ROOT / "scripts/tailscale/plan-proxmox-ssh.py")
PLANNER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PLANNER)


class PlanTest(unittest.TestCase):
    def setUp(self):
        self.tags = {node: ["tag:proxmox"] for node in ("daisy", "crocus", "muscari", "iris")}
        self.policy = {
            "tagOwners": {"tag:newmachine": ["autogroup:admin"]},
            "grants": [{"src": ["*"], "dst": ["tag:newmachine", "tag:proxmox"], "ip": ["*"]}],
            "ssh": [
                {"action": "accept", "src": ["tag:newmachine", "autogroup:members"], "dst": ["tag:proxmox"], "users": ["root"]},
                {"action": "accept", "src": ["tag:newmachine"], "dst": ["tag:newmachine"], "users": ["root"]},
            ],
            "sshTests": [{"src": "tag:newmachine", "dst": ["tag:newmachine"], "accept": ["root"]}],
        }

    def test_change_is_scoped_idempotent_and_preserves_input(self):
        original = copy.deepcopy(self.policy)
        result = PLANNER.plan(self.policy, self.tags)
        self.assertEqual(self.policy, original)
        self.assertEqual(result["ssh"][0]["src"], ["autogroup:members"])
        self.assertEqual(result["ssh"][1], original["ssh"][1])
        self.assertEqual(result["grants"], original["grants"])
        self.assertEqual(result["tagOwners"], original["tagOwners"])
        self.assertEqual(result["sshTests"][0], original["sshTests"][0])
        self.assertIn({"src": "tag:newmachine", "dst": ["tag:proxmox"], "deny": ["root"]}, result["sshTests"])
        self.assertEqual(result, PLANNER.plan(result, self.tags))

    def test_overlapping_tag_refuses_candidate(self):
        self.tags["daisy"].append("tag:newmachine")
        with self.assertRaisesRegex(ValueError, "only tag:proxmox"):
            PLANNER.plan(self.policy, self.tags)

    def test_missing_node_refuses_candidate(self):
        del self.tags["iris"]
        with self.assertRaises(ValueError):
            PLANNER.plan(self.policy, self.tags)

    def test_additional_proxmox_rule_refuses_candidate(self):
        extra = copy.deepcopy(self.policy["ssh"][1])
        extra["dst"].append("tag:proxmox")
        self.policy["ssh"].append(extra)
        with self.assertRaisesRegex(ValueError, "unexpected SSH rules"):
            PLANNER.plan(self.policy, self.tags)


if __name__ == "__main__":
    unittest.main()
