#!/usr/bin/env python3
"""Régression #847 : patch minimal, idempotence et protection de la config live."""
import importlib.util
from pathlib import Path
import stat
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("stt_language", ROOT / "hosts/hyacinth/scripts/configure-stt-language.py")
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

CONFIG = """# configuration privée
model: unchanged
stt:
  enabled: true
  provider: local
  local:
    model: base
    language: '' # garder le commentaire
    initial_prompt: vocabulaire
other:
  token: placeholder-only
"""


class LanguageTests(unittest.TestCase):
    def test_explicit_both_languages_preserves_content(self):
        actual = module.patch(CONFIG)
        self.assertIn("stt:\n  language: fr\n", actual)
        self.assertIn("language: fr # garder le commentaire", actual)
        self.assertIn("initial_prompt: vocabulaire", actual)
        self.assertIn("token: placeholder-only", actual)
        self.assertEqual(module.patch(actual), actual)

    def test_overrides_global_default(self):
        actual = module.patch(CONFIG.replace("stt:\n", "stt:\n  language: en # hérité\n"))
        self.assertIn("language: fr # hérité", actual)
        self.assertEqual(actual.count("language: fr"), 2)

    def test_missing_local_language(self):
        actual = module.patch(CONFIG.replace("    language: '' # garder le commentaire\n", ""))
        self.assertEqual(actual.count("language: fr"), 2)

    def test_refuses_ambiguous_or_unreviewed_config(self):
        for bad in [CONFIG.replace("provider: local", "provider: groq"),
                    CONFIG.replace("model: base", "model: turbo"),
                    CONFIG.replace("  enabled: true", "  enabled: true\n  enabled: false"),
                    "stt: {provider: local, local: {model: base}}\n"]:
            with self.subTest(config=bad), self.assertRaises(ValueError):
                module.patch(bad)

    def test_private_backup_atomic_apply_and_idempotence(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "config.yaml"
            path.write_text(CONFIG)
            path.chmod(0o600)
            result = module.apply(path)
            self.assertTrue(result["changed"])
            backup = Path(result["backup"])
            self.assertEqual(backup.read_text(), CONFIG)
            self.assertEqual(stat.S_IMODE(backup.stat().st_mode), 0o600)
            self.assertEqual(stat.S_IMODE(path.stat().st_mode), 0o600)
            self.assertFalse(module.apply(path)["changed"])
            self.assertEqual(len(list(Path(directory).glob("*.before-stt-*"))), 1)

    def test_notion_preserves_existing_vocabulary(self):
        actual = module.patch(CONFIG, add_notion=True)
        self.assertIn('initial_prompt: "vocabulaire, Notion"', actual)
        self.assertEqual(module.patch(actual, add_notion=True), actual)

    def test_notion_creates_missing_prompt(self):
        actual = module.patch(CONFIG.replace("    initial_prompt: vocabulaire\n", ""), add_notion=True)
        self.assertIn('initial_prompt: "Notion"', actual)

    def test_refuses_global_prompt_override(self):
        with self.assertRaises(ValueError):
            module.patch(CONFIG.replace("stt:\n", "stt:\n  prompt: other\n"), add_notion=True)

    def test_refuses_symlink(self):
        with tempfile.TemporaryDirectory() as directory:
            target = Path(directory) / "real.yaml"
            target.write_text(CONFIG)
            link = Path(directory) / "config.yaml"
            link.symlink_to(target)
            with self.assertRaises(ValueError):
                module.apply(link)
            self.assertEqual(target.read_text(), CONFIG)


if __name__ == "__main__":
    unittest.main()
