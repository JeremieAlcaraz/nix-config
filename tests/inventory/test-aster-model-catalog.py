#!/usr/bin/env python3
from __future__ import annotations

import importlib.util
import json
import stat
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
MODULE_PATH = ROOT / "hosts/aster/scripts/aster-model-catalog.py"
SPEC = importlib.util.spec_from_file_location("aster_model_catalog", MODULE_PATH)
assert SPEC and SPEC.loader
catalog = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(catalog)


class AsterModelCatalogTests(unittest.TestCase):
    def test_catalog_sanitizes_and_finds_unique_luna_default(self) -> None:
        models = catalog.parse_catalog(
            {
                "data": [
                    {"id": "gpt-6.0-luna", "name": "GPT-6 Luna"},
                    {"id": "gpt-5.3-codex-spark"},
                    {"id": "bad model id"},
                ]
            }
        )
        self.assertEqual([model["id"] for model in models], ["clover/gpt-5.3-codex-spark", "clover/gpt-6.0-luna"])
        self.assertEqual(catalog.luna_default(models), "clover/gpt-6.0-luna")

    def test_luna_default_fails_closed_when_ambiguous(self) -> None:
        models = catalog.parse_catalog({"data": [{"id": "gpt-6-luna"}, {"id": "gpt-6-luna-preview"}]})
        with self.assertRaisesRegex(ValueError, "exactly one"):
            catalog.luna_default(models)

    def test_env_update_is_atomic_and_preserves_mode(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            env_path = Path(directory) / ".env"
            env_path.write_text("GITHUB_CLASSIC_TOKEN=secret\nPI_ENRICH_MODEL=clover/old\n")
            env_path.chmod(0o600)
            catalog.write_env_value(env_path, "PI_ENRICH_MODEL", "clover/gpt-6-luna")
            self.assertEqual(catalog.read_env_value(env_path, "PI_ENRICH_MODEL"), "clover/gpt-6-luna")
            self.assertIn("GITHUB_CLASSIC_TOKEN=secret", env_path.read_text())
            self.assertEqual(stat.S_IMODE(env_path.stat().st_mode), 0o600)

    def test_pi_config_contains_catalog_and_selected_model(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            harness = Path(directory)
            (harness / "settings.json").write_text(json.dumps({"enabledModels": ["openai/other", "clover/old"]}))
            models = catalog.parse_catalog({"data": [{"id": "gpt-6-luna", "name": "GPT-6 Luna"}]})
            catalog.update_pi_config(harness, "https://clover.example/v1", Path("/secret/key"), models, "clover/gpt-6-luna")
            provider = json.loads((harness / "models.json").read_text())["providers"]["clover"]
            settings = json.loads((harness / "settings.json").read_text())
            self.assertEqual(provider["models"][0]["id"], "gpt-6-luna")
            self.assertEqual(settings["defaultModel"], "gpt-6-luna")
            self.assertEqual(settings["enabledModels"], ["clover/gpt-6-luna", "openai/other"])


if __name__ == "__main__":
    unittest.main()
