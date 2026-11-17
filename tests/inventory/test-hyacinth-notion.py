#!/usr/bin/env python3
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / 'hosts/hyacinth/scripts/notion-secrets.sh'


class NotionTests(unittest.TestCase):
    def test_single_source_is_1password(self):
        import json
        decl = json.loads((ROOT / 'hosts/hyacinth/services/hermes-gateway/hermes-env-secrets.json').read_text())
        self.assertEqual(decl['keys']['NOTION_API_KEY'], decl['keys']['NOTION_API_TOKEN'])
        self.assertTrue(decl['keys']['NOTION_API_KEY'].startswith('op://'))
        self.assertNotIn('sops', SCRIPT.read_text())
        self.assertFalse((ROOT / 'hosts/hyacinth/scripts/import-notion-secret.py').exists())

    def test_apply_refused_without_ssh(self):
        with tempfile.TemporaryDirectory() as tmp:
            for name in ('ssh', 'sops'):
                path = Path(tmp) / name
                path.write_text('#!/bin/sh\nexit 98\n'); path.chmod(0o700)
            result = subprocess.run(['bash', str(SCRIPT), 'apply', 'hyacinth'],
                                    env={**os.environ, 'PATH': tmp + ':' + os.environ['PATH']}, capture_output=True)
            self.assertEqual(result.returncode, 2)

    def test_runtime_worker_is_check_only(self):
        text = (ROOT / 'hosts/hyacinth/scripts/notion-runtime.py').read_text()
        self.assertIn("choices=('check',)", text)
        self.assertNotIn('def apply', text)


if __name__ == '__main__':
    unittest.main()
