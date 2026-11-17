#!/usr/bin/env python3
"""Tests hors ligne de hosts/hyacinth/scripts/configure-models.py (nécessite ruamel.yaml).

Lancer : uv run --with ruamel.yaml python3 tests/inventory/test-hyacinth-models.py
"""
import importlib.util
import json
import os
from pathlib import Path
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location("configure_models", ROOT / "hosts/hyacinth/scripts/configure-models.py")
cm = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(cm)
DECL = (ROOT / "hosts/hyacinth/services/hermes-gateway/hermes-models.json").read_text()

CONFIG = """model:
  default: gpt-6-luna
  provider: clover
  base_url: https://host.tailnet.example/v1
  api_mode: codex_responses
  key_env: CLOVER_API_KEY
providers:
  clover:
    name: Clover Codex via CLIProxyAPI
    api: https://host.tailnet.example/v1
    key_env: CLOVER_API_KEY
    default_model: gpt-5.6-luna
    transport: codex_responses
  other:
    name: Keep me
    api: http://localhost:1/v1
fallback_providers:
  - provider: clover
    model: gpt-5.6-luna
    base_url: https://host.tailnet.example/v1
auxiliary:
""" + "".join(
    f"""  {task}:
    provider: clover
    model: gpt-5.3-codex-spark
    base_url: ''
    api_key: ''
    timeout: 120
""" for task in json.loads(DECL)["auxiliary"]["tasks"]
) + """  kanban_decomposer:
    provider: auto
    model: ''
platforms:
  matrix:
    enabled: false
"""


class ModelsTest(unittest.TestCase):
    def test_plan_only_touches_managed_keys(self):
        result, updated = cm.plan(CONFIG, DECL)
        self.assertNotIn("model", result["changes"])
        self.assertNotIn("providers.clover", result["changes"])
        data = cm.YAML(typ="safe").load(updated)
        self.assertEqual(data["providers"]["other"], {"name": "Keep me", "api": "http://localhost:1/v1"})
        self.assertEqual(data["platforms"], {"matrix": {"enabled": False}})
        self.assertEqual(data["auxiliary"]["kanban_decomposer"], {"provider": "auto", "model": ""})
        self.assertEqual(data["auxiliary"]["vision"]["timeout"], 120)
        self.assertEqual(data["auxiliary"]["vision"]["model"], "claude-haiku-5-5")
        self.assertEqual(data["fallback_providers"][0]["provider"], "clover-claude")
        self.assertEqual(data["fallback_providers"][1]["model"], "gpt-5.6-luna")

    def test_converged_config_is_unchanged(self):
        _, updated = cm.plan(CONFIG, DECL)
        result, again = cm.plan(updated, DECL)
        self.assertEqual(result["changes"], [])
        self.assertEqual(again, updated)

    def test_apply_requires_fingerprint_and_refuses_drift(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "config.yaml"
            path.write_text(CONFIG)
            os.chmod(path, 0o600)
            result, _ = cm.plan(CONFIG, DECL)
            path.write_text(CONFIG + "extra: 1\n")
            with self.assertRaisesRegex(ValueError, "fingerprint mismatch"):
                cm.apply(path, DECL, result["fingerprint"])
            self.assertEqual(path.read_text(), CONFIG + "extra: 1\n")

    def test_apply_writes_private_backup(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "config.yaml"
            path.write_text(CONFIG)
            os.chmod(path, 0o600)
            result, _ = cm.plan(CONFIG, DECL)
            out = cm.apply(path, DECL, result["fingerprint"])
            self.assertTrue(out["changed"])
            backup = Path(out["backup"])
            self.assertEqual(backup.read_text(), CONFIG)
            self.assertEqual(backup.stat().st_mode & 0o777, 0o600)
            self.assertEqual(path.stat().st_mode & 0o777, 0o600)
            second, _ = cm.plan(path.read_text(), DECL)
            self.assertFalse(cm.apply(path, DECL, second["fingerprint"])["changed"])

    def test_undeclared_provider_refused(self):
        decl = json.loads(DECL)
        decl["fallback_providers"].append({"provider": "ghost", "model": "x"})
        with self.assertRaisesRegex(ValueError, "undeclared provider"):
            cm.plan(CONFIG, json.dumps(decl))

    def test_missing_aux_task_refused(self):
        with self.assertRaisesRegex(ValueError, "auxiliary task missing"):
            cm.plan(CONFIG.replace("  vision:", "  vision_renamed:"), DECL)


if __name__ == "__main__":
    unittest.main()
