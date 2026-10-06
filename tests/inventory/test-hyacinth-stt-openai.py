#!/usr/bin/env python3
import importlib.util
from pathlib import Path
import stat
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("stt_openai", ROOT / "hosts/hyacinth/scripts/configure-stt-openai.py")
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
CONFIG = """model: clover-unchanged
stt:
  provider: local
  local:
    model: base
    language: fr
    initial_prompt: Notion
  openai:
    model: whisper-1
other:
  token: placeholder
"""
KEY = "sk-" + "test-placeholder-not-a-real-secret" * 2


class OpenAITests(unittest.TestCase):
    def test_only_stt_changes_and_local_preserved(self):
        before = m.yaml.safe_load(CONFIG)
        after_text = m.patch_config(CONFIG)
        after = m.yaml.safe_load(after_text)
        self.assertEqual(after['model'], before['model'])
        self.assertEqual(after['other'], before['other'])
        self.assertEqual(after['stt']['local'], before['stt']['local'])
        self.assertEqual(after['stt']['provider'], 'openai')
        self.assertEqual(after['stt']['openai']['model'], 'whisper-1')
        self.assertEqual(after['stt']['openai']['base_url'], 'https://api.openai.com/v1')
        self.assertEqual(after['stt']['openai']['language'], 'fr')
        self.assertEqual(m.patch_config(after_text), after_text)

    def test_preserve_existing_env(self):
        original = 'CLOVER_API_KEY=placeholder\n'
        actual = m.patch_env(original, KEY)
        self.assertTrue(actual.startswith(original))
        self.assertEqual(m.patch_env(actual, KEY), actual)

    def test_fail_closed(self):
        for text in [CONFIG.replace('provider: local', 'provider: groq'),
                     CONFIG.replace('    model: whisper-1', '    api_key: existing'),
                     CONFIG.replace('    model: whisper-1', '    base_url: https://other.example/v1'),
                     CONFIG.replace('stt:\n', 'stt:\n  provider: openai\n')]:
            with self.subTest(text=text), self.assertRaises(ValueError):
                m.patch_config(text)
        for text, key in [('VOICE_TOOLS_OPENAI_KEY=other\n', KEY), ('', 'bad'),
                          ('VOICE_TOOLS_OPENAI_KEY=a\nVOICE_TOOLS_OPENAI_KEY=b\n', KEY)]:
            with self.assertRaises(ValueError):
                m.patch_env(text, key)

    def test_private_backups_and_idempotence(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            (home/'config.yaml').write_text(CONFIG)
            (home/'.env').write_text('CLOVER_API_KEY=placeholder\n')
            result = m.apply(home, KEY)
            self.assertEqual(len(result['backups']), 2)
            for path in result['backups']:
                self.assertEqual(stat.S_IMODE(Path(path).stat().st_mode), 0o600)
            self.assertFalse(m.apply(home, KEY)['changed'])
            self.assertEqual(stat.S_IMODE((home/'.env').stat().st_mode), 0o600)
            self.assertEqual(stat.S_IMODE((home/'config.yaml').stat().st_mode), 0o600)

    def test_invalid_key_does_not_activate(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            (home/'config.yaml').write_text(CONFIG)
            (home/'.env').write_text('')
            with self.assertRaises(ValueError):
                m.apply(home, 'bad')
            self.assertEqual((home/'config.yaml').read_text(), CONFIG)


if __name__ == '__main__':
    unittest.main()
