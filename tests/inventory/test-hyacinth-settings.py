#!/usr/bin/env python3
"""Tests hors ligne de hosts/hyacinth/scripts/configure-settings.py (nécessite ruamel.yaml).

Lancer : uv run --with ruamel.yaml python3 tests/inventory/test-hyacinth-settings.py
"""
import importlib.util
import os
from pathlib import Path
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location("configure_settings", ROOT / "hosts/hyacinth/scripts/configure-settings.py")
cs = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(cs)
DECL = (ROOT / "hosts/hyacinth/services/hermes-gateway/hermes-settings.yaml").read_text()
EXTRA = set(cs.YAML(typ="safe").load(DECL)["outside_hermes_schema"])


def known(dotted):
    """Faux vérificateur Hermes : ne connaît pas les clés listées hors schéma."""
    return dotted not in EXTRA and "typo" not in dotted


CONFIG = """model:
  default: gpt-6-luna
  provider: clover
agent:
  max_turns: 60
  personalities:
    kawaii: keep me
display:
  personality: ''
  streaming: false
stt:
  enabled: true
  openai:
    model: whisper-1
platforms:
  matrix:
    enabled: true
auxiliary:
  vision:
    provider: clover-claude
    timeout: 120
"""


def converged():
    _, text = cs.plan(CONFIG, DECL, known)
    return text


class SettingsTest(unittest.TestCase):
    def test_plan_sets_declared_leaves_and_keeps_the_rest(self):
        result, updated = cs.plan(CONFIG, DECL, known)
        keys = {c["key"]: c for c in result["changes"]}
        self.assertEqual(keys["agent.max_turns"]["from"], 60)
        self.assertEqual(keys["display.personality"]["to"], "kawaii")
        self.assertEqual(keys["platforms.matrix.enabled"]["to"], False)
        self.assertIn("auxiliary.web_extract.timeout", keys)
        data = cs.YAML(typ="safe").load(updated)
        self.assertEqual(data["model"], {"default": "gpt-6-luna", "provider": "clover"})
        self.assertEqual(data["agent"]["personalities"], {"kawaii": "keep me"})
        self.assertEqual(data["stt"]["openai"], {"model": "whisper-1", "language": "fr", "base_url": "https://api.openai.com/v1"})
        self.assertEqual(data["auxiliary"]["vision"], {"provider": "clover-claude", "timeout": 120})
        self.assertEqual(data["stt"]["prompt"], "Notion. Créer une tâche dans la base de données de Notion.")

    def test_fresh_config_gets_every_setting(self):
        result, updated = cs.plan("", DECL, known)
        self.assertEqual(len(result["changes"]), result["managed"])
        again, _ = cs.plan(updated, DECL, known)
        self.assertEqual(again["changes"], [])

    def test_converged_config_is_unchanged(self):
        text = converged()
        result, again = cs.plan(text, DECL, known)
        self.assertEqual(result["changes"], [])
        self.assertEqual(again, text)

    def test_hand_edit_is_shown_and_old_fingerprint_refused(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "config.yaml"
            text = converged()
            path.write_text(text)
            os.chmod(path, 0o600)
            before, _ = cs.plan(text, DECL, known)
            edited = text.replace("personality: 'kawaii'", "personality: pirate")
            self.assertNotEqual(edited, text)
            path.write_text(edited)
            result, _ = cs.plan(edited, DECL, known)
            self.assertEqual(result["changes"], [{"key": "display.personality", "from": "pirate", "to": "kawaii"}])
            with self.assertRaisesRegex(ValueError, "fingerprint mismatch"):
                cs.apply(path, DECL, before["fingerprint"], known)
            self.assertEqual(path.read_text(), edited)

    def test_apply_writes_private_backup_and_is_idempotent(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "config.yaml"
            path.write_text(CONFIG)
            os.chmod(path, 0o600)
            result, _ = cs.plan(CONFIG, DECL, known)
            out = cs.apply(path, DECL, result["fingerprint"], known)
            self.assertTrue(out["changed"])
            backup = Path(out["backup"])
            self.assertEqual(backup.read_text(), CONFIG)
            self.assertEqual(backup.stat().st_mode & 0o777, 0o600)
            self.assertEqual(path.stat().st_mode & 0o777, 0o600)
            second, _ = cs.plan(path.read_text(), DECL, known)
            self.assertFalse(cs.apply(path, DECL, second["fingerprint"], known)["changed"])

    def test_unknown_key_refused(self):
        decl = DECL.replace("    max_turns: 90\n", "    max_turns: 90\n    typo_turns: 3\n")
        with self.assertRaisesRegex(ValueError, "unknown Hermes key: agent.typo_turns"):
            cs.plan(CONFIG, decl, known)

    def test_stale_outside_schema_entry_refused(self):
        decl = DECL.replace("  - stt.prompt\n", "  - stt.prompt\n  - stt.gone\n")
        with self.assertRaisesRegex(ValueError, "undeclared keys: stt.gone"):
            cs.plan(CONFIG, decl, known)

    def test_secret_and_model_keys_refused(self):
        secret = DECL.replace("  web:\n", "  web:\n    api_key: x\n")
        with self.assertRaisesRegex(ValueError, "secret-like key"):
            cs.plan(CONFIG, secret, known)
        model = DECL.replace("    web_extract:\n", "    web_extract:\n      model: other\n")
        with self.assertRaisesRegex(ValueError, "managed by hermes-models.json"):
            cs.plan(CONFIG, model, known)


if __name__ == "__main__":
    unittest.main()
